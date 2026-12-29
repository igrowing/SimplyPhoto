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
import '../timing.dart';

void main() {
  late Directory folder;
  late SqliteDatabase db;
  late FakeIndex index;
  late FakeAccess access;
  late LibraryUpdater updater;
  late LibraryRepository photos;
  final files = <String, MetadataResult>{};
  final readPaths = <String>[];

  Future<List<MetadataResult>> readFiles(List<String> paths) async {
    readPaths.addAll(paths);
    return [for (final path in paths) files[path] ?? const MetadataFound(PhotoMetadata())];
  }

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('simplyphoto_test');
    db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
    index = FakeIndex();
    access = FakeAccess(fullAccess);
    files.clear();
    readPaths.clear();
    updater = LibraryUpdater(
      db: db,
      index: index,
      access: access,
      readFiles: readFiles,
      findMissing: nothingMissing,
      bin: const OwnRecycleBin(),
    );
    photos = LibraryRepository(
      db: db,
      index: index,
      updater: updater,
      recycleBin: const OwnRecycleBin(),
      readCameraData: (path) async =>
          path.endsWith('damaged.jpg') ? throw const FormatException('damaged') : const CameraData(camera: 'Acme'),
    );
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  Future<List<String>> shown([SortOrder order = SortOrder.initial]) async {
    final list = await photos.photos(const CameraPhotos(), order);
    return [
      for (var i = 0; i < list.length; i++)
        switch (await photos.sortValue(list[i].id, SortField.name)) {
          NameValue(:final name) => p.posix.basename(name),
          _ => '?',
        },
    ];
  }

  test('OPS-11 a command does not wait until the whole index was read, which goes on after it', () async {
    index.rows = [for (var i = 1; i <= 8000; i++) mediaRow(i, 'DCIM/Camera/$i.jpg')];
    await updater.update();
    for (final read in [updater.update, updater.rebuild]) {
      index.pages = 0;
      final reading = read();
      while (index.pages == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(await updater.exclusive(() async => index.pages), lessThan(4));
      await reading;
      if (read == updater.rebuild) expect(index.pages, greaterThan(8), reason: 'it is over when all is read');
      await updater.update();
      expect(photos.isReading, isFalse);
      expect((await photos.photos(const CameraPhotos(), SortOrder.initial)).length, 8000);
    }
  });

  test('CAM-1 the Camera tab shows the photos of camera folders only, newest first', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/a.jpg'),
      mediaRow(2, 'DCIM/100ANDRO/b.jpg'),
      mediaRow(3, 'DCIM/Screenshots/c.jpg'),
      mediaRow(4, 'DCIM/Camera/Burst/d.jpg'),
      mediaRow(5, 'DCIM/Camera/.thumbnails/e.jpg'),
    ];
    files['/no-such-volume/DCIM/Camera/a.jpg'] = MetadataFound(PhotoMetadata(taken: DateTime.utc(2024, 5)));
    files['/no-such-volume/DCIM/100ANDRO/b.jpg'] = MetadataFound(PhotoMetadata(taken: DateTime.utc(2025, 5)));
    await updater.update();
    expect(await shown(), ['b.jpg', 'a.jpg', 'd.jpg']);
  });

  test('LIB-22 thumbnails are not in the library', () async {
    index.rows = [mediaRow(1, 'DCIM/.thumbnails/1.jpg')];
    await updater.update();
    expect((await db.get('SELECT count(*) AS n FROM photo'))['n'], 0);
  });

  test('LIB-23 documents that the system calls images are not in the library', () async {
    index.rows = [
      mediaRow(1, 'Download/book.djvu', mimeType: 'image/vnd.djvu'),
      mediaRow(2, 'Download/BOOK.DJV'),
      mediaRow(3, 'Download/book', mimeType: 'image/x-djvu'),
      mediaRow(4, 'Download/a.jpg'),
    ];
    await updater.update();
    expect([for (final row in await db.getAll('SELECT path FROM photo')) row['path']], ['Download/a.jpg']);
  });

  test('LIB-24 AVI videos are left out on a phone that does not play them', () async {
    index.rows = [
      mediaRow(1, 'Movies/a.avi', isVideo: true, mimeType: 'video/avi'),
      mediaRow(2, 'Movies/B.AVI', isVideo: true, mimeType: 'application/octet-stream'),
      mediaRow(3, 'Movies/c.mp4', isVideo: true, mimeType: 'video/mp4'),
    ];
    Future<List<Object?>> read({required bool playsAvi}) async {
      await db.execute('DELETE FROM photo');
      await db.execute("DELETE FROM setting WHERE key = 'index.state'");
      final updater = LibraryUpdater(
        db: db,
        index: index,
        access: access,
        readFiles: readFiles,
        findMissing: nothingMissing,
        bin: const OwnRecycleBin(),
        playsAvi: playsAvi,
      );
      await updater.update();
      return [for (final row in await db.getAll('SELECT path FROM photo ORDER BY media_id')) row['path']];
    }

    expect(await read(playsAvi: true), ['Movies/a.avi', 'Movies/B.AVI', 'Movies/c.mp4']);
    expect(await read(playsAvi: false), ['Movies/c.mp4']);
  });

  test('LIB-11, LIB-12 the photo decides about its date, not the media index', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/none.jpg', taken: 1700000000000),
      mediaRow(2, 'DCIM/Camera/own.jpg', taken: 1700000000000),
      mediaRow(3, 'DCIM/Camera/v.mp4', taken: 1700000000000, isVideo: true, mimeType: 'video/mp4'),
      mediaRow(4, 'DCIM/Camera/g.gif', taken: 1700000000000, mimeType: 'image/gif'),
    ];
    files['/no-such-volume/DCIM/Camera/own.jpg'] = MetadataFound(PhotoMetadata(taken: DateTime.utc(2020, 2, 3, 4)));
    files['/no-such-volume/DCIM/Camera/g.gif'] = const MetadataFound(null);
    await updater.update();
    final taken = {for (final row in await db.getAll('SELECT path, taken FROM photo')) row['path']: row['taken']};
    expect(taken['DCIM/Camera/none.jpg'], isNull);
    expect(taken['DCIM/Camera/own.jpg'], DateTime.utc(2020, 2, 3, 4).millisecondsSinceEpoch);
    final local = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    expect(taken['DCIM/Camera/v.mp4'], 1700000000000 + local.timeZoneOffset.inMilliseconds);
    expect(taken['DCIM/Camera/g.gif'], isNull);
  });

  test('LIB-8 a file is read again only if it was modified', () async {
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg')];
    await updater.update();
    expect(readPaths, hasLength(2));
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg', modified: 2000)];
    await updater.update();
    expect(readPaths.skip(2), ['/no-such-volume/DCIM/Camera/b.jpg']);
  });

  test('a file that cannot be opened now is tried again at the next update', () async {
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg')];
    files['/no-such-volume/DCIM/Camera/a.jpg'] = const MetadataUnreadable('busy');
    await updater.update();
    files['/no-such-volume/DCIM/Camera/a.jpg'] = const MetadataFound(PhotoMetadata(rating: 4));
    await updater.update();
    expect((await db.get('SELECT rating FROM photo'))['rating'], 4);
  });

  test(
    'LIB-5 a photo the index has not dated yet is shown, sorted last by change date, and read again later',
    () async {
      index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg')];
      await updater.update();
      index.rows = [
        mediaRow(1, 'DCIM/Camera/a.jpg', modified: null),
        mediaRow(2, 'DCIM/Camera/b.jpg'),
        mediaRow(3, 'DCIM/Camera/c.jpg', modified: null),
      ];
      await updater.update();
      expect(await shown(const SortOrder(SortField.name, descending: false)), ['a.jpg', 'b.jpg', 'c.jpg']);
      expect((await shown(const SortOrder(SortField.modified, descending: false))).first, 'b.jpg');
      final list = await photos.photos(const CameraPhotos(), const SortOrder(SortField.name, descending: false));
      expect(await photos.sortValue(list[0].id, SortField.modified), isNull);
      readPaths.clear();
      index.rows = [
        mediaRow(1, 'DCIM/Camera/a.jpg'),
        mediaRow(2, 'DCIM/Camera/b.jpg'),
        mediaRow(3, 'DCIM/Camera/c.jpg'),
      ];
      await updater.update();
      expect(readPaths, ['/no-such-volume/DCIM/Camera/c.jpg', '/no-such-volume/DCIM/Camera/a.jpg']);
    },
  );

  test('LIB-9 vanished photos are no longer shown, and are known again when they return', () async {
    final rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg')];
    index.rows = rows;
    await updater.update();
    final before = await db.getAll('SELECT id, path FROM photo ORDER BY path');
    index.rows = [rows.first];
    await updater.update();
    expect(await shown(), ['a.jpg']);
    index.rows = rows;
    await updater.update();
    expect(await shown(), hasLength(2));
    expect(await db.getAll('SELECT id, path FROM photo ORDER BY path'), before);
  });

  test('PRM-6 without permission, and if the index fails, no photo is removed', () async {
    index.rows = [for (var i = 0; i < 300; i++) mediaRow(i, 'DCIM/Camera/$i.jpg')];
    await updater.update();
    access.now = const AccessState(sdk: 36);
    index.rows = [];
    await updater.update();
    expect(await shown(), hasLength(300));
    access.now = fullAccess;
    index
      ..rows = [mediaRow(1, 'DCIM/Camera/1.jpg')]
      ..failure = StateError('interrupted');
    await updater.update();
    expect(await shown(), hasLength(300));
  });

  test('an unchanged index is not read again, a change of the permission is noticed', () async {
    index
      ..rows = [mediaRow(1, 'DCIM/Camera/a.jpg')]
      ..currentVersion = '1';
    await updater.update();
    await updater.update();
    expect(index.reads, 1);
    access.now = const AccessState(sdk: 36, selectedOnly: true);
    await updater.update();
    expect(index.reads, 2);
  });

  test('LIB-6 an index without a version is not read again while its content is the same', () async {
    index
      ..rows = [mediaRow(1, 'DCIM/Camera/a.jpg')]
      ..currentFingerprint = 'a';
    await updater.update();
    await updater.update();
    expect(index.reads, 1);
    index
      ..rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg')]
      ..currentFingerprint = 'b';
    await updater.update();
    expect(index.reads, 2);
    expect(await shown(), hasLength(2));
  });

  test('LIB-9 a file that is gone is noticed although the index stays the same, and read once for it', () async {
    index
      ..rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg')]
      ..currentFingerprint = 'a';
    final gone = <String>{};
    final other = LibraryUpdater(
      db: db,
      index: index,
      access: access,
      readFiles: readFiles,
      findMissing: (_, paths) async => gone.intersection(paths.toSet()),
      bin: const OwnRecycleBin(),
    );
    addTearDown(other.dispose);
    await other.update();
    gone.add('DCIM/Camera/a.jpg');
    await other.update();
    expect(await shown(), ['b.jpg']);
    await other.update();
    expect(index.reads, 2);
  });

  test('AUT-8 only the first reading fills the library, also after a new start of the app', () async {
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg')];
    LibraryUpdater start() {
      final other = LibraryUpdater(
        db: db,
        index: index,
        access: access,
        readFiles: readFiles,
        findMissing: nothingMissing,
        bin: const OwnRecycleBin(),
      );
      addTearDown(other.dispose);
      return other;
    }

    Future<List<bool>> fillings(LibraryUpdater updater) async {
      final seen = <bool>[];
      final subscription = updater.changes.listen((_) => seen.add(updater.isFilling));
      await updater.update();
      await pumpEventQueue();
      await subscription.cancel();
      return seen;
    }

    final first = start();
    expect(first.isFilling, isTrue);
    final during = await fillings(first);
    expect((during.first, during.last), (true, false));
    expect(await fillings(first), everyElement(isFalse));
    expect(await fillings(start()), everyElement(isFalse));
  });

  test('PRM-5 photos the user takes back from the selection are no longer shown', () async {
    access.now = const AccessState(sdk: 36, selectedOnly: true);
    index
      ..currentVersion = '1'
      ..rows = [mediaRow(1, 'DCIM/Camera/a.jpg'), mediaRow(2, 'DCIM/Camera/b.jpg')];
    await updater.update();
    // The system does not count another selection as a change of the index.
    index.rows = [mediaRow(2, 'DCIM/Camera/b.jpg')];
    await updater.update();
    expect(await shown(), ['b.jpg']);
  });

  test('LIB-5 a burst of changes leads to one update', () async {
    updater.start();
    for (var i = 0; i < 5; i++) {
      index.changed.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(index.reads, 1);
  });

  test('GAL-27 sorts by every order, photos without a value last', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/a.jpg', modified: 3, size: 30, width: 10, height: 50),
      mediaRow(2, 'DCIM/Camera/b.jpg', modified: 1, size: 10, width: 40, height: 20),
      mediaRow(3, 'DCIM/Camera/c.jpg', modified: 2, size: null, width: null, height: null),
    ];
    files['/no-such-volume/DCIM/Camera/a.jpg'] = MetadataFound(
      PhotoMetadata(taken: DateTime.utc(2024), latitude: 10, longitude: 1, rating: 2),
    );
    files['/no-such-volume/DCIM/Camera/b.jpg'] = MetadataFound(
      PhotoMetadata(taken: DateTime.utc(2023), latitude: -5, longitude: 1, rating: 5),
    );
    await updater.update();
    const expected = {
      SortField.date: ('bac', 'abc'),
      SortField.name: ('abc', 'cba'),
      SortField.place: ('bac', 'abc'),
      SortField.rating: ('cab', 'bac'),
      SortField.modified: ('bca', 'acb'),
      SortField.width: ('bac', 'abc'),
      SortField.size: ('bac', 'abc'),
    };
    for (final MapEntry(key: field, value: (up, down)) in expected.entries) {
      String text(List<String> names) => names.map((name) => name[0]).join();
      expect(text(await shown(SortOrder(field, descending: false))), up, reason: '$field ascending');
      expect(text(await shown(SortOrder(field, descending: true))), down, reason: '$field descending');
    }
  });

  test('settings are remembered', () async {
    final settings = DatabaseSettingsStore(db);
    expect(await settings.read('x'), isNull);
    await settings.write('x', '1');
    await settings.write('x', '2');
    expect(await settings.read('x'), '2');
  });

  test('LIB-18 a damaged library is replaced and the app is told', () async {
    final path = p.join(folder.path, 'damaged.db');
    await File(path).writeAsString('this is no database ' * 500);
    var told = false;
    final opened = await openLibraryDatabase(path, onRebuilt: () => told = true);
    expect(told, isTrue);
    expect((await opened.get('SELECT count(*) AS n FROM photo'))['n'], 0);
    await opened.close();
  });

  test('VID-7 hides all videos, CAM-4 uses the chosen camera folders', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/a.jpg'),
      mediaRow(2, 'DCIM/Camera/v.mp4', isVideo: true, mimeType: 'video/mp4'),
      mediaRow(3, 'DCIM/OpenCamera/o.jpg'),
    ];
    await updater.update();
    expect(await shown(const SortOrder(SortField.name, descending: false)), ['a.jpg', 'v.mp4']);
    var changes = 0;
    final subscription = photos.changes.listen((_) => changes++);
    photos.options = photos.options.withVideos(shown: false);
    expect(await shown(), ['a.jpg']);
    final folders = await photos.folders();
    expect([for (final folder in folders) (folder.path, folder.count)], [('DCIM/Camera', 1), ('DCIM/OpenCamera', 1)]);
    photos.options = photos.options
        .withCameraFolder(folders[0], isIncluded: false)
        .withCameraFolder(folders[1], isIncluded: true);
    expect(await shown(), ['o.jpg']);
    photos.options = photos.options.withCameraFolder(folders[1], isIncluded: false);
    expect(await shown(), isEmpty);
    expect(changes, 3);
    await subscription.cancel();
  });

  test('DET-4 the details hold what is known, also if the file is damaged', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/a.jpg', modified: null),
      mediaRow(2, 'damaged.jpg'),
      mediaRow(3, 'v.mp4', isVideo: true, mimeType: 'video/mp4'),
    ];
    files['/no-such-volume/DCIM/Camera/a.jpg'] = const MetadataFound(PhotoMetadata(latitude: 1, longitude: 2));
    await updater.update();
    Future<PhotoDetails> details(int mediaId) async {
      final row = await db.get('SELECT id FROM photo WHERE media_id = ?', [mediaId]);
      return await photos.details(PhotoId(row['id'] as int)) ?? (throw StateError('no details'));
    }

    final photo = await details(1);
    expect((photo.folder, photo.name, photo.size, photo.camera.camera), ('DCIM/Camera', 'a.jpg', 10, 'Acme'));
    expect((photo.taken, photo.modified, photo.latitude, photo.longitude), (null, null, 1.0, 2.0));
    final damaged = await details(2);
    expect((damaged.folder, damaged.name, damaged.camera.camera), ('', 'damaged.jpg', null));
    final video = await details(3);
    expect((video.video?.bitrate, video.camera.camera), (1000000, null));
    expect(await photos.details(const PhotoId(99)), isNull);
  });

  test('LIB-19 a rebuild reads every photo again and tells if that failed', () async {
    index
      ..rows = [mediaRow(1, 'DCIM/Camera/a.jpg')]
      ..currentVersion = '1';
    await updater.update();
    final before = await db.get('SELECT id FROM photo');
    readPaths.clear();
    await photos.rebuild();
    expect((index.reads, readPaths.single), (2, '/no-such-volume/DCIM/Camera/a.jpg'));
    expect((await db.get('SELECT id FROM photo'))['id'], before['id']);
    index.failure = StateError('no index');
    await expectLater(photos.rebuild(), throwsStateError);
    expect(await shown(), ['a.jpg']);
  });

  group('albums:', () {
    late Directory storage;

    PhotoFolder at(String path) => PhotoFolder(volume: 'primary', path: path, count: 0);

    /// Creates a file for each path and tells the index.
    Future<void> fill(List<String> paths) async {
      for (final path in paths) {
        await File(p.join(storage.path, path)).create(recursive: true);
      }
      index.rows = [
        for (final (i, path) in paths.indexed) mediaRow(i + 1, path, modified: 1000 + i, isVideo: path.endsWith('mp4')),
      ];
      await updater.update();
    }

    /// The index sees what the disk holds, as after a scan.
    void followDisk() => index.onScan = () {
      final files = [
        for (final file in storage.listSync(recursive: true).whereType<File>())
          p.posix.joinAll(p.split(p.relative(file.path, from: storage.path))),
      ];
      // Moving a folder does not change the date of its files.
      final dates = {for (final row in index.rows) p.posix.basename(row.path): row.modified};
      index.rows = [
        for (final (i, path) in files.indexed) mediaRow(100 + i, path, modified: dates[p.posix.basename(path)]),
      ];
    };

    Future<List<String>> namesOf(AlbumId album) async {
      final list = await photos.photos(AlbumPhotos(album), const SortOrder(SortField.name, descending: false));
      return [for (var i = 0; i < list.length; i++) (await photos.details(list[i].id))?.name ?? '?'];
    }

    Matcher refuses(FolderProblem problem) =>
        throwsA(isA<FolderException>().having((e) => e.problem, 'problem', problem));

    setUp(() async {
      storage = await Directory(p.join(folder.path, 'storage')).create();
      index.roots = {'primary': storage.path};
    });

    test('COL-7, COL-9 an album shows its own photos only, a messenger all its folders', () async {
      await fill([
        'Pictures/Pets/a.jpg',
        'Pictures/Pets/Birds/b.jpg',
        'Pictures/Pets/c.mp4',
        'WhatsApp/Media/WhatsApp Images/d.jpg',
        'WhatsApp/Media/WhatsApp Images/Sent/e.jpg',
        'DCIM/Camera/f.jpg',
      ]);
      expect(await namesOf(FolderAlbumId(at('Pictures/Pets'))), ['a.jpg', 'c.mp4']);
      expect(await namesOf(const MessengerAlbumId(Messenger.whatsApp)), unorderedEquals(['d.jpg', 'e.jpg']));
      expect(await namesOf(const FixedAlbumId(FixedAlbum.allPhotos)), hasLength(5));
      expect(await namesOf(const FixedAlbumId(FixedAlbum.allVideos)), ['c.mp4']);
      expect(await namesOf(const FixedAlbumId(FixedAlbum.everything)), hasLength(6));
    });

    test('COL-3 a folder counts its photos and videos and knows the newest', () async {
      await fill([for (var i = 0; i < 6; i++) 'Pictures/Pets/$i.jpg', 'Pictures/Pets/v.mp4', 'Pictures/x.jpg']);
      final contents = {for (final content in await photos.folderContents()) content.folder.path: content};
      final pets = contents['Pictures/Pets'] ?? (throw StateError('no pets'));
      expect((pets.images, pets.videos, pets.bytes, pets.folder.count), (6, 1, 70, 7));
      final names = [for (final photo in pets.cover) (await photos.details(photo.entry.id))?.name];
      expect(names, ['5.jpg', '4.jpg', '3.jpg', '2.jpg', 'v.mp4']);
      expect(contents['Pictures']?.images, 1);
    });

    test('COL-13 a hidden album is hidden everywhere, its subfolders are not', () async {
      await fill(['Pictures/Pets/a.jpg', 'Pictures/Pets/Birds/b.jpg', 'Viber/media/Viber Images/c.jpg']);
      photos.options = const LibraryOptions()
          .withHidden(FolderAlbumId(at('pictures/pets')), isHidden: true)
          .withHidden(const MessengerAlbumId(Messenger.viber), isHidden: true);
      expect(await namesOf(const FixedAlbumId(FixedAlbum.everything)), ['b.jpg']);
      expect(await namesOf(FolderAlbumId(at('Pictures/Pets'))), isEmpty);
      expect([for (final folder in await photos.folders()) folder.path], ['Pictures/Pets/Birds']);
      expect([for (final content in await photos.folderContents()) content.folder.path], ['Pictures/Pets/Birds']);
      expect([
        for (final folder in await photos.hiddenFolders()) (folder.path, folder.count),
      ], unorderedEquals([('Pictures/Pets', 1), ('Viber/media/Viber Images', 1)]));
      photos.options = const LibraryOptions();
      expect(await namesOf(const FixedAlbumId(FixedAlbum.everything)), hasLength(3));
    });

    test('VIE-29 tells whether a photo may still be shown', () async {
      await fill(['Pictures/Pets/a.jpg']);
      expect(await photos.isShown('content://media/external/images/media/1'), isTrue);
      expect(await photos.isShown('content://media/external/images/media/2'), isFalse);
      photos.options = const LibraryOptions().withHidden(FolderAlbumId(at('Pictures/Pets')), isHidden: true);
      expect(await photos.isShown('content://media/external/images/media/1'), isFalse);
    });

    test('LIB-17 photos of a renamed folder and of its subfolders stay the same photos', () async {
      await fill(['Pictures/Pets/a.jpg', 'Pictures/Pets/Birds/b.jpg', 'Pictures/Pets2/c.jpg']);
      await db.execute('UPDATE photo SET rating = 4');
      final before = {for (final row in await db.getAll('SELECT id, path FROM photo')) row['path']: row['id']};
      followDisk();
      final renamed = await photos.renameFolder(at('Pictures/Pets'), 'Animals');
      expect(renamed.path, 'Pictures/Animals');
      await updater.update();
      final after = {
        for (final row in await db.getAll('SELECT id, path, rating FROM photo WHERE missing_since IS NULL'))
          row['path']: (row['id'], row['rating']),
      };
      expect(after, {
        'Pictures/Animals/a.jpg': (before['Pictures/Pets/a.jpg'], 4),
        'Pictures/Animals/Birds/b.jpg': (before['Pictures/Pets/Birds/b.jpg'], 4),
        'Pictures/Pets2/c.jpg': (before['Pictures/Pets2/c.jpg'], 4),
      });
      expect(File(p.join(storage.path, 'Pictures/Animals/Birds/b.jpg')).existsSync(), isTrue);
      expect(index.scans, hasLength(1));
    });

    test('OPS-25 an album moves with its subfolders into another one, and stays the same album', () async {
      await fill(['Pictures/Flowers/a.jpg', 'Pictures/Flowers/Roses/b.jpg', 'Pictures/Pets/c.jpg']);
      await db.execute('UPDATE photo SET rating = 4');
      followDisk();
      final (flowers, pets) = (at('Pictures/Flowers'), at('Pictures/Pets'));
      final moved = await photos.moveFolderInto(pets, flowers);
      expect(moved.path, 'Pictures/Pets/Flowers');
      await updater.update();
      expect(await namesOf(FolderAlbumId(moved)), ['a.jpg']);
      expect(await namesOf(FolderAlbumId(at('Pictures/Pets/Flowers/Roses'))), ['b.jpg']);
      expect(await namesOf(FolderAlbumId(pets)), ['c.jpg']);
      expect((await db.get('SELECT count(*) AS n FROM photo WHERE rating = 4'))['n'], 3);
      // It is there already.
      expect((await photos.moveFolderInto(pets, moved)).path, moved.path);
      // And back.
      expect((await photos.moveFolderInto(at('Pictures'), moved)).path, 'Pictures/Flowers');
      expect(File(p.join(storage.path, 'Pictures/Flowers/Roses/b.jpg')).existsSync(), isTrue);
    });

    test('FOL-11, FOL-16 a folder that is not there yet can be a destination, on a storage that is there', () async {
      await fill(['Pictures/Pets/a.jpg']);
      expect(await photos.checkFolder(at('Movies')), isNull);
      expect(await photos.checkFolder(at('Movies/Trips')), isNull);
      expect(Directory(p.join(storage.path, 'Movies')).existsSync(), isFalse, reason: 'only asked');
      expect(await photos.checkFolder(at('Pictures/Pets')), isNull);
      expect(
        await photos.checkFolder(const PhotoFolder(volume: 'gone', path: 'DCIM', count: 0)),
        FailureReason.missing,
      );
    });

    test('OPS-25, OPS-3 a folder of the same name is neither overwritten nor mixed with the moved one', () async {
      await fill(['Pictures/Flowers/a.jpg', 'Pictures/Pets/Flowers/a.jpg']);
      followDisk();
      final (flowers, pets) = (at('Pictures/Flowers'), at('Pictures/Pets'));
      expect((await photos.freePlaceIn(pets, flowers)).path, 'Pictures/Pets/Flowers(1)');
      final first = await photos.freePlaceIn(pets, flowers);
      final second = await photos.freePlaceIn(pets, flowers, planned: [first]);
      expect(second.path, 'Pictures/Pets/Flowers(2)', reason: 'two albums of the same name, copied together');
      expect((await photos.moveFolderInto(pets, flowers)).path, 'Pictures/Pets/Flowers(1)');
      for (final name in ['Flowers', 'Flowers(1)']) {
        expect(File(p.join(storage.path, 'Pictures/Pets/$name/a.jpg')).existsSync(), isTrue);
      }
      await expectLater(
        photos.moveFolderInto(at('Pictures/Pets/Flowers'), pets),
        refuses(FolderProblem.name),
        reason: 'into itself',
      );
    });

    test('13.2 a folder can get another case or a path', () async {
      await fill(['Pictures/pets/a.jpg']);
      followDisk();
      await photos.renameFolder(at('Pictures/pets'), 'Pets');
      expect(Directory(p.join(storage.path, 'Pictures')).listSync().map((f) => p.basename(f.path)), ['Pets']);
      final moved = await photos.renameFolder(at('Pictures/Pets'), 'Family/2024/Pets');
      expect(await namesOf(FolderAlbumId(moved)), ['a.jpg']);
      expect(File(p.join(storage.path, 'Family/2024/Pets/a.jpg')).existsSync(), isTrue);
    });

    test('13.2 a rename that fails changes nothing', () async {
      await fill(['Pictures/Pets/a.jpg', 'Pictures/Friends/b.jpg']);
      final pets = at('Pictures/Pets');
      await expectLater(photos.renameFolder(pets, 'Friends'), refuses(FolderProblem.exists));
      // Where case does not matter, as in the shared storage of a phone, it is the same folder in any case.
      if (Directory(p.join(storage.path, 'pictures')).existsSync()) {
        await expectLater(photos.renameFolder(pets, 'friends'), refuses(FolderProblem.exists));
      }
      await expectLater(photos.renameFolder(pets, 'a:b'), refuses(FolderProblem.name));
      await expectLater(photos.renameFolder(at('Pictures/Gone'), 'New'), refuses(FolderProblem.failed));
      // The library refuses the new names.
      await db.execute(
        "CREATE TRIGGER refuse BEFORE UPDATE OF path ON photo BEGIN SELECT raise(ABORT, 'refused'); END",
      );
      await expectLater(photos.renameFolder(pets, 'Animals'), throwsA(anything));
      await db.execute('DROP TRIGGER refuse');
      expect(File(p.join(storage.path, 'Pictures/Pets/a.jpg')).existsSync(), isTrue);
      expect(await namesOf(FolderAlbumId(pets)), ['a.jpg']);
    });

    test('COL-22 creates a real folder in Pictures, but none that exists or may not be named so', () async {
      final folder = await photos.createFolder('Holiday');
      expect(folder.path, 'Pictures/Holiday');
      expect(await photos.folderExists(folder), isTrue);
      await expectLater(photos.createFolder('Holiday'), refuses(FolderProblem.exists));
      await expectLater(photos.createFolder('.hidden'), refuses(FolderProblem.name));
      await expectLater(photos.createFolder('../Holiday2'), refuses(FolderProblem.name));
      index.roots = {};
      await expectLater(photos.createFolder('Other'), refuses(FolderProblem.failed));
    });

    test('COL-12 removes a folder only if nothing is in it', () async {
      await fill(['Pictures/Pets/a.jpg']);
      expect(await photos.removeEmptyFolder(at('Pictures/Pets')), isFalse);
      expect(File(p.join(storage.path, 'Pictures/Pets/a.jpg')).existsSync(), isTrue);
      final folder = await photos.createFolder('Holiday');
      expect(await photos.removeEmptyFolder(folder), isTrue);
      expect(await photos.folderExists(folder), isFalse);
    });

    test('COL-23 hides with .nomedia only, and shows the folder again', () async {
      await fill(['Pictures/Pets/a.jpg']);
      final mark = File(p.join(storage.path, 'Pictures/Pets/.nomedia'));
      await photos.setHiddenFromAllApps(at('Pictures/Pets'), isHidden: true);
      expect((mark.existsSync(), mark.lengthSync()), (true, 0));
      expect(index.scans.single, contains('gone []'));
      await photos.setHiddenFromAllApps(at('Pictures/Pets'), isHidden: false);
      expect(mark.existsSync(), isFalse);
      expect(index.scans.last, contains('.nomedia'));
      expect(File(p.join(storage.path, 'Pictures/Pets/a.jpg')).existsSync(), isTrue);
      await photos.setHiddenFromAllApps(at('Pictures/Gone'), isHidden: false);
      await expectLater(
        photos.setHiddenFromAllApps(at('Pictures/Gone'), isHidden: true),
        refuses(FolderProblem.failed),
      );
    });

    test('FOL-7 a folder another app hid with .nomedia can be shown again', () async {
      await fill(['Pictures/Pets/a.jpg']);
      final mark = File(p.join(storage.path, 'Pictures/Pets/.nomedia'))..createSync();
      final listed = index.rows;
      index.rows = [];
      await updater.update();
      expect(await photos.folderContents(), isEmpty);
      index.onScan = () => index.rows = listed;
      await photos.setHiddenFromAllApps(at('Pictures/Pets'), isHidden: false);
      await updater.update();
      expect(mark.existsSync(), isFalse);
      expect((await photos.folderContents()).single.folder.path, 'Pictures/Pets');
    });

    test('COL-23 says so if the system deletes .nomedia again', () async {
      await fill(['Pictures/Pets/a.jpg']);
      index.onScan = () => File(p.join(storage.path, 'Pictures/Pets/.nomedia')).deleteSync();
      await expectLater(
        photos.setHiddenFromAllApps(at('Pictures/Pets'), isHidden: true),
        refuses(FolderProblem.failed),
      );
    });

    test('13.2 a command on a folder does not wait until all photos are read', () async {
      index.rows = [for (var i = 0; i < 3000; i++) mediaRow(i + 1, 'Pictures/Pets/$i.jpg', modified: i + 1)];
      final reading = updater.update();
      while (readPaths.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await photos.createFolder('Holiday');
      expect(readPaths.length, lessThan(3000));
      await reading;
      await updater.update();
      expect(readPaths.toSet(), hasLength(3000));
    });

    test('NFR-3 50 000 photos in 500 folders are put into albums in under half a second', () async {
      index.rows = [
        for (var i = 0; i < 50000; i++)
          mediaRow(i, 'Pictures/${i % 500}/$i.mp4', taken: 1600000000000 + i, isVideo: true),
      ];
      await updater.update();
      await expectWithin(
        const Duration(milliseconds: 500),
        () async => expect(await photos.folderContents(), hasLength(500)),
      );
    });
  });

  test('NFR-3 50 000 photos are sorted in under half a second', () async {
    index.rows = [
      for (var i = 0; i < 50000; i++) mediaRow(i, 'DCIM/Camera/$i.mp4', taken: 1600000000000 + i, isVideo: true),
    ];
    await updater.update();
    await expectWithin(const Duration(milliseconds: 500), () async {
      expect((await photos.photos(const CameraPhotos(), SortOrder.initial)).length, 50000);
    });
  });
}
