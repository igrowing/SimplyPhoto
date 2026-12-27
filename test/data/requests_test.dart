import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:sqlite_async/sqlite_async.dart';

import '../fakes.dart';

void main() {
  late Directory folder;
  late SqliteDatabase db;
  late FakeIndex index;
  late LibraryUpdater updater;
  late LibraryRepository photos;
  var runsElsewhere = false;
  var updatesElsewhere = 0;

  setUp(() async {
    runsElsewhere = false;
    updatesElsewhere = 0;
    folder = await Directory.systemTemp.createTemp('simplyphoto_test');
    db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
    index = FakeIndex()..roots = {'primary': folder.path.replaceAll(r'\', '/')};
    updater = LibraryUpdater(
      findMissing: nothingMissing,
      db: db,
      index: index,
      access: FakeAccess(fullAccess),
      readFiles: (paths) async => [for (final _ in paths) const MetadataFound(PhotoMetadata())],
      bin: const OwnRecycleBin(),
      updateElsewhere: () async {
        if (runsElsewhere) updatesElsewhere++;
        return runsElsewhere;
      },
    );
    photos = LibraryRepository(db: db, index: index, updater: updater, recycleBin: const OwnRecycleBin());
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  ForeignFile file(String path) =>
      ForeignFile(uri: 'content://other/1', name: p.posix.basename(path), volume: 'primary', path: path);

  test('VIE-22 a file is found by its place, but not one the user hides', () async {
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'Pictures/Secret/b.jpg')];
    await updater.update();
    expect(await photos.find(file('DCIM/Camera/a.jpg')), isNotNull);
    expect(await photos.find(file('DCIM/Camera/c.jpg')), isNull);
    expect(await photos.find(const ForeignFile(uri: 'content://mail/1', name: 'a.jpg')), isNull);
    photos.options = photos.options.withHidden(
      const FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Secret', count: 1)),
      isHidden: true,
    );
    expect(await photos.find(file('Pictures/Secret/b.jpg')), isNull);
  });

  test('VIE-23 a photo from elsewhere can be shown and shared without being in the library', () async {
    const mail = ForeignFile(uri: 'content://mail/1', name: 'trip.png', mimeType: 'image/png', size: 12);
    final id = photos.openForeign(mail, PhotoKind.image);
    expect(id.isForeign, isTrue);
    final list = await photos.photos(ChosenPhotos.of([id]), SortOrder.initial);
    expect(list.length, 1);
    expect(list[0].id, id);
    final address = await photos.address(id);
    expect((address.uri, address.mimeType), ('content://mail/1', 'image/png'));
    final details = await photos.details(id);
    expect((details?.name, details?.size), ('trip.png', 12));
    expect((await db.get('SELECT count(*) AS n FROM photo'))['n'], 0);
  });

  test('VIE-23 only the photos of the folder that are not known yet are read', () async {
    index.rows = [mediaRow(1, 'Trip/a.jpg')];
    await updater.update();
    final trip = await Directory(p.join(folder.path, 'Trip', 'Below')).create(recursive: true);
    for (final name in ['a.jpg', 'b.jpg', 'notes.txt', 'Below/c.jpg']) {
      await File(p.join(trip.parent.path, name)).writeAsString('x');
    }
    index.onScan = () => index.rows = [mediaRow(1, 'Trip/a.jpg'), mediaRow(2, 'Trip/b.jpg')];
    await photos.readFolder(const PhotoFolder(volume: 'primary', path: 'Trip', count: 0));
    expect(index.scans, [allOf(contains('/Trip/b.jpg]'), isNot(contains('a.jpg')), isNot(contains('txt')))]);
    expect(await photos.find(file('Trip/b.jpg')), isNotNull);
  });

  test('25.1 only photos of the wanted types are shown', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/a.jpg'),
      mediaRow(2, 'DCIM/Camera/b.png', mimeType: 'image/png'),
      mediaRow(3, 'DCIM/Camera/c.mp4', isVideo: true, mimeType: 'video/mp4'),
    ];
    await updater.update();
    Future<int> count(List<String> types) async {
      photos.options = const LibraryOptions().withTypes(types);
      return (await photos.photos(const CameraPhotos(), SortOrder.initial)).length;
    }

    expect(await count(const []), 3);
    expect(await count(const ['image/*']), 2);
    expect(await count(const ['image/png', 'video/*']), 2);
    final contents = await photos.folderContents();
    expect(contents, hasLength(1));
  });

  test('GAL-33 the app updates the library if it runs beside the screen that chooses', () async {
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg')];
    runsElsewhere = true;
    var changes = 0;
    final subscription = updater.changes.listen((_) => changes++);
    await updater.update();
    await pumpEventQueue();
    expect((updatesElsewhere, index.reads), (1, 0));
    expect(changes, 1);
    runsElsewhere = false;
    await updater.update();
    expect(index.reads, 1);
    await subscription.cancel();
  });
}
