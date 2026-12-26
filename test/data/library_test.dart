import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:sqlite_async/sqlite_async.dart';

import '../fakes.dart';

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
    updater = LibraryUpdater(db: db, index: index, access: access, readFiles: readFiles);
    photos = LibraryRepository(
      db: db,
      index: index,
      updater: updater,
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

  test('CAM-1 the Camera tab shows the photos of camera folders only, newest first', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/a.jpg'),
      mediaRow(2, 'DCIM/100ANDRO/b.jpg'),
      mediaRow(3, 'DCIM/Screenshots/c.jpg'),
      mediaRow(4, 'DCIM/Camera/Burst/d.jpg'),
      mediaRow(5, 'DCIM/Camera/.thumbnails/e.jpg'),
    ];
    files['/root/DCIM/Camera/a.jpg'] = MetadataFound(PhotoMetadata(taken: DateTime.utc(2024, 5)));
    files['/root/DCIM/100ANDRO/b.jpg'] = MetadataFound(PhotoMetadata(taken: DateTime.utc(2025, 5)));
    await updater.update();
    expect(await shown(), ['b.jpg', 'a.jpg', 'd.jpg']);
  });

  test('LIB-22 thumbnails are not in the library', () async {
    index.rows = [mediaRow(1, 'DCIM/.thumbnails/1.jpg')];
    await updater.update();
    expect((await db.get('SELECT count(*) AS n FROM photo'))['n'], 0);
  });

  test('LIB-11, LIB-12 the photo decides about its date, not the media index', () async {
    index.rows = [
      mediaRow(1, 'DCIM/Camera/none.jpg', taken: 1700000000000),
      mediaRow(2, 'DCIM/Camera/own.jpg', taken: 1700000000000),
      mediaRow(3, 'DCIM/Camera/v.mp4', taken: 1700000000000, isVideo: true, mimeType: 'video/mp4'),
      mediaRow(4, 'DCIM/Camera/g.gif', taken: 1700000000000, mimeType: 'image/gif'),
    ];
    files['/root/DCIM/Camera/own.jpg'] = MetadataFound(PhotoMetadata(taken: DateTime.utc(2020, 2, 3, 4)));
    files['/root/DCIM/Camera/g.gif'] = const MetadataFound(null);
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
    expect(readPaths.skip(2), ['/root/DCIM/Camera/b.jpg']);
  });

  test('a file that cannot be opened now is tried again at the next update', () async {
    index.rows = [mediaRow(1, 'DCIM/Camera/a.jpg')];
    files['/root/DCIM/Camera/a.jpg'] = const MetadataUnreadable('busy');
    await updater.update();
    files['/root/DCIM/Camera/a.jpg'] = const MetadataFound(PhotoMetadata(rating: 4));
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
      expect(readPaths, ['/root/DCIM/Camera/c.jpg', '/root/DCIM/Camera/a.jpg']);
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
    files['/root/DCIM/Camera/a.jpg'] = MetadataFound(
      PhotoMetadata(taken: DateTime.utc(2024), latitude: 10, longitude: 1, rating: 2),
    );
    files['/root/DCIM/Camera/b.jpg'] = MetadataFound(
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
    files['/root/DCIM/Camera/a.jpg'] = const MetadataFound(PhotoMetadata(latitude: 1, longitude: 2));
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
    expect((index.reads, readPaths.single), (2, '/root/DCIM/Camera/a.jpg'));
    expect((await db.get('SELECT id FROM photo'))['id'], before['id']);
    index.failure = StateError('no index');
    await expectLater(photos.rebuild(), throwsStateError);
    expect(await shown(), ['a.jpg']);
  });

  test('NFR-3 50 000 photos are sorted in under half a second', () async {
    index.rows = [
      for (var i = 0; i < 50000; i++) mediaRow(i, 'DCIM/Camera/$i.mp4', taken: 1600000000000 + i, isVideo: true),
    ];
    await updater.update();
    final watch = Stopwatch()..start();
    final list = await photos.photos(const CameraPhotos(), SortOrder.initial);
    expect(list.length, 50000);
    expect(watch.elapsedMilliseconds, lessThan(500));
  });
}
