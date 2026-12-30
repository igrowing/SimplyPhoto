import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:sqlite_async/sqlite_async.dart';

import '../fakes.dart';

/// A JPEG without metadata.
final Uint8List _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0, 2, 0, 0, 0, 0, 1, 2, 3, 4, 0xFF, 0xD9]);

void main() {
  late Directory folder;
  late SqliteDatabase db;
  late FakeIndex index;
  late LibraryUpdater updater;
  late LibraryRepository photos;

  File file(String name) => File(p.join(folder.path, 'DCIM', 'Camera', name));

  /// Tells the index about all files, as the system does after a scan.
  void fillIndex() {
    final found = file('x').parent.listSync().whereType<File>().where((f) => !p.basename(f.path).startsWith('.'));
    index.rows = [
      for (final (i, f) in ([...found]..sort((a, b) => a.path.compareTo(b.path))).indexed)
        mediaRow(
          i + 1,
          'DCIM/Camera/${p.basename(f.path)}',
          size: f.lengthSync(),
          modified: f.lastModifiedSync().millisecondsSinceEpoch ~/ 1000,
          isVideo: f.path.endsWith('mp4'),
          taken: f.path.endsWith('mp4') ? 1700000000000 : null,
          mimeType:
              const {'.mp4': 'video/mp4', '.heic': 'image/heic', '.png': 'image/png'}[p.extension(f.path)] ??
              'image/jpeg',
        ),
    ];
  }

  Future<void> addFiles(Map<String, List<int>> contents) async {
    for (final MapEntry(:key, :value) in contents.entries) {
      await file(key).create(recursive: true);
      await file(key).writeAsBytes(value);
      await file(key).setLastModified(DateTime(2024, 3, 4, 5, 6, 7));
    }
    fillIndex();
    await updater.update();
  }

  Future<PhotoId> idOf(String name) async {
    final row = await db.get('SELECT id FROM photo WHERE path = ?', ['DCIM/Camera/$name']);
    return PhotoId(row['id'] as int);
  }

  Future<PhotoDetails> details(String name) async =>
      await photos.details(await idOf(name)) ?? (throw StateError('no details'));

  Future<ChangeReport> change(List<String> names, MetadataChange change) async =>
      photos.changeMetadata([for (final name in names) await idOf(name)], change);

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('simplyphoto_test');
    db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
    index = FakeIndex()
      ..roots = {'primary': folder.path}
      ..onScan = fillIndex;
    updater = LibraryUpdater(db: db, index: index, access: FakeAccess(fullAccess), bin: const OwnRecycleBin());
    photos = LibraryRepository(db: db, index: index, updater: updater, recycleBin: const OwnRecycleBin());
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  const favourite = MetadataChange(addedTags: [favoriteTag]);

  test('TAG-3, LIB-14 a favourite is written into the photo, and its dates stay', () async {
    await addFiles({'a.jpg': _jpeg, 'b.jpg': _jpeg});
    final modified = file('a.jpg').lastModifiedSync();
    final report = await change(['a.jpg'], favourite);
    expect((report.done, report.total, report.failures.length, report.libraryOnly), (1, 1, 0, 0));
    expect(latin1.decode(file('a.jpg').readAsBytesSync()), contains('favorite'));
    expect(file('a.jpg').lastModifiedSync(), modified);
    expect(file('b.jpg').readAsBytesSync(), _jpeg);
    expect(file('a.jpg').parent.listSync(), hasLength(2));
    expect((await details('a.jpg')).tags, ['favorite']);
    expect(await photos.marks(), {await idOf('a.jpg'): const PhotoMarks(isFavourite: true, hasOtherTags: false)});
    expect(index.scans.single, contains('a.jpg'));
    // The update that follows finds nothing to do.
    await updater.update();
    expect((await details('a.jpg')).tags, ['favorite']);
  });

  test('VID-13 the place in a video survives an update and a new name, but not another content', () async {
    await addFiles({'a.mp4': List.filled(100, 1)});
    final id = await idOf('a.mp4');
    expect(await photos.stoppedAt(id), isNull);
    await photos.saveStoppedAt(id, const Duration(milliseconds: 61500));
    await addFiles({'b.jpg': _jpeg});
    expect(await photos.stoppedAt(id), const Duration(milliseconds: 61500));
    await photos.renamePhoto(id, 'c');
    fillIndex();
    await updater.update();
    expect(await photos.stoppedAt(await idOf('c.mp4')), const Duration(milliseconds: 61500));
    await addFiles({'c.mp4': List.filled(200, 2)});
    expect(await photos.stoppedAt(await idOf('c.mp4')), isNull);
    // A video of another app is not in the library.
    await photos.saveStoppedAt(const PhotoId(-1), const Duration(seconds: 5));
    expect(await photos.stoppedAt(const PhotoId(-1)), isNull);
  });

  /// A JPEG that holds a small clip, as an older phone stores it.
  Uint8List motionJpeg() {
    List<int> box(String type, int size) => [0, 0, 0, size + 8, ...latin1.encode(type), ...List.filled(size, 1)];
    final clip = [...box('ftyp', 8), ...box('moov', 20), ...box('mdat', 50)];
    final xmp = utf8.encode(
      'http://ns.adobe.com/xap/1.0/\u0000<x:xmpmeta xmlns:x="adobe:ns:meta/">'
      '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description '
      'xmlns:c="http://ns.google.com/photos/1.0/camera/" c:MicroVideoOffset="${clip.length}"/></rdf:RDF></x:xmpmeta>',
    );
    final head = [0xFF, 0xD8, 0xFF, 0xE1, xmp.length + 2 >> 8, xmp.length + 2 & 0xFF, ...xmp];
    return Uint8List.fromList([...head, ..._jpeg.sublist(2), ...clip]);
  }

  Future<Map<String, bool>> motions() async {
    final list = await photos.photos(const CameraPhotos(), SortOrder.initial);
    return {for (var i = 0; i < list.length; i++) (await photos.details(list[i].id))?.name ?? '?': list[i].isMotion};
  }

  test('VIE-31 VIE-35 motion photos are known, also as a copy, after an edit, and until the clip is gone', () async {
    await addFiles({'a.jpg': motionJpeg(), 'b.jpg': _jpeg});
    expect(await motions(), {'a.jpg': true, 'b.jpg': false});
    final id = await idOf('a.jpg');
    final before = await photos.motionClip(id);
    expect(before, isNotNull);
    expect((await photos.changeMetadata([id], const MetadataChange(title: TextChange('Longer than before')))).done, 1);
    fillIndex();
    await updater.update();
    expect(await motions(), {'a.jpg': true, 'b.jpg': false});
    final after = await photos.motionClip(id);
    expect(after?.length, before?.length);
    expect(after?.offset, greaterThan(before?.offset ?? 0));
    await addFiles({'a.jpg': _jpeg});
    expect(await motions(), {'a.jpg': false, 'b.jpg': false});
    expect(await photos.motionClip(id), isNull);
    await file('a.jpg').delete();
    await expectLater(photos.motionClip(id), throwsA(isA<PhotoUnavailable>()));
  });

  /// Takes away what version 14 did and what version 13 added.
  void removeVersion13(sqlite.Database db) => db
    ..execute('ALTER TABLE photo DROP COLUMN motion')
    ..execute('DELETE FROM _migrations WHERE id >= 13');

  test('VIE-35 photos of 0.5.21 are read again, as they may hold a clip', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion13(old);
    for (final (i, (name, type, kind)) in const [
      ('a.jpg', 'image/jpeg', 0),
      ('b.heic', 'image/heic', 0),
      ('c.png', 'image/png', 0),
      ('d.mp4', 'video/mp4', 1),
    ].indexed) {
      old.execute(
        'INSERT INTO photo (media_id, volume, path, folder, kind, mime_type, modified, seen, metadata_read, title) '
        "VALUES (?, 'primary', ?, 'DCIM', ?, ?, 5, 1, 1, 'kept')",
        [i + 1, 'DCIM/$name', kind, type],
      );
    }
    old.close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final rows = await upgraded.getAll('SELECT metadata_read, motion, title FROM photo ORDER BY path');
    expect(
      [for (final row in rows) row.values],
      [
        [0, 0, 'kept'],
        [0, 0, 'kept'],
        [1, 0, 'kept'],
        [1, 0, 'kept'],
      ],
    );
    await upgraded.close();
  });

  test('VIE-35 photos of 0.5.25 without a clip are read again, as Huawei clips were not found', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path)..execute('DELETE FROM _migrations WHERE id = 14');
    for (final (i, (name, type, motion)) in const [
      ('a.jpg', 'image/jpeg', 0),
      ('b.jpg', 'image/jpeg', 1),
      ('c.png', 'image/png', 0),
    ].indexed) {
      old.execute(
        'INSERT INTO photo (media_id, volume, path, folder, kind, mime_type, modified, seen, metadata_read, motion) '
        "VALUES (?, 'primary', ?, 'DCIM', 0, ?, 5, 1, 1, ?)",
        [i + 1, 'DCIM/$name', type, motion],
      );
    }
    old.close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final rows = await upgraded.getAll('SELECT metadata_read FROM photo ORDER BY path');
    expect([for (final row in rows) row['metadata_read']], [0, 1, 1]);
    await upgraded.close();
  });

  /// Takes away what version 12 added.
  void removeVersion12(sqlite.Database db) {
    removeVersion13(db);
    db
      ..execute('ALTER TABLE photo DROP COLUMN stopped_at')
      ..execute('DELETE FROM _migrations WHERE id = 12');
  }

  test('VID-13 videos of 0.5.18 stay, and begin at their beginning', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion12(old);
    old
      ..execute(
        'INSERT INTO photo (media_id, volume, path, folder, kind, modified, seen) '
        "VALUES (1, 'primary', 'DCIM/a.mp4', 'DCIM', 1, 5, 1)",
      )
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    expect((await upgraded.get('SELECT path, stopped_at FROM photo')).values, ['DCIM/a.mp4', null]);
    await upgraded.close();
  });

  /// Takes away what version 11 added.
  void removeVersion11(sqlite.Database db) {
    removeVersion12(db);
    db
      ..execute('ALTER TABLE person DROP COLUMN main_face')
      ..execute('DELETE FROM _migrations WHERE id = 11');
  }

  test('PEO-24 persons of 0.5.13 stay, and the app chooses their faces', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion11(old);
    old
      ..execute("INSERT INTO person (id, name, clear, hidden) VALUES (1, 'Ann', 1, 1)")
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final person = await upgraded.get('SELECT name, clear, hidden, main_face FROM person');
    expect(person.values, ['Ann', 1, 1, null]);
    await upgraded.close();
  });

  /// Takes away what version 10 added.
  void removeVersion10(sqlite.Database db) {
    removeVersion11(db);
    db
      ..execute('ALTER TABLE person DROP COLUMN hidden')
      ..execute('DELETE FROM _migrations WHERE id = 10');
  }

  test('NFR-18 persons of 0.5.11 stay, and nobody is hidden', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion10(old);
    old
      ..execute("INSERT INTO person (id, name, clear) VALUES (1, 'Ann', 1)")
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final person = await upgraded.get('SELECT name, clear, hidden FROM person');
    expect((person['name'], person['clear'], person['hidden']), ('Ann', 1, 0));
    await upgraded.close();
  });

  /// Takes away what version 9 added.
  void removeVersion9(sqlite.Database db) {
    removeVersion10(db);
    db.execute('DELETE FROM _migrations WHERE id = 9');
  }

  test('NFR-18 persons of 0.5.7 stay, and the app has to look again who has an album', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    old
      ..execute("INSERT INTO person (id, name, clear) VALUES (1, 'Ann', 1), (2, NULL, 0)")
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final persons = await upgraded.getAll('SELECT name, clear FROM person ORDER BY id');
    expect([for (final person in persons) (person['name'], person['clear'])], [('Ann', 2), (null, 2)]);
    await upgraded.close();
  });

  /// Takes away what version 8 added.
  void removeVersion8(sqlite.Database db) => db
    ..execute('ALTER TABLE face DROP COLUMN scattered')
    ..execute('DELETE FROM _migrations WHERE id = 8');

  test('NFR-18 persons of 0.5.5 are grouped anew unless the user decided something about them', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    removeVersion8(old);
    old.execute("INSERT INTO person (id, name) VALUES (1, NULL), (2, 'Ann'), (3, NULL), (4, NULL)");
    // Person 3 was merged, and a face was taken out of person 4.
    for (final (person, part) in [(1, null), (2, null), (3, null), (3, 9), (4, null), (null, 5)]) {
      old.execute(
        'INSERT INTO face (photo_id, x1, y1, x2, y2, aspect, quality, vector, version, person, part, placed) '
        "VALUES (1, 0.1, 0.1, 0.3, 0.3, 1, 1, x'00', 1, ?, ?, 1)",
        [person, part],
      );
    }
    old
      ..execute('INSERT INTO not_person VALUES (6, 4)')
      ..execute('INSERT INTO different_person VALUES (1, 2), (2, 3)')
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final faces = await upgraded.getAll('SELECT person, placed FROM face ORDER BY id');
    expect(
      [for (final face in faces) (face['person'], face['placed'])],
      [
        (null, 0), (2, 1), (3, 1), (3, 1), (4, 1), (null, 0), //
      ],
    );
    expect([for (final row in await upgraded.getAll('SELECT id FROM person ORDER BY id')) row['id']], [2, 3, 4]);
    expect((await upgraded.get('SELECT one FROM different_person'))['one'], 2);
    await upgraded.close();
  });

  /// Takes away what version 7 added.
  void removeVersion7(sqlite.Database db) => db
    ..execute('ALTER TABLE face DROP COLUMN part')
    ..execute('DELETE FROM _migrations WHERE id = 7');

  test('NFR-18 the library of 0.5.4 is upgraded and keeps its faces', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    removeVersion8(old);
    removeVersion7(old);
    old
      ..execute("""
        INSERT INTO face (photo_id, x1, y1, x2, y2, aspect, quality, vector, version, person, placed)
        VALUES (1, 0.1, 0.1, 0.3, 0.3, 1, 1, x'00', 1, 5, 1)""")
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final face = await upgraded.get('SELECT person, part FROM face');
    expect((face['person'], face['part']), (5, null));
    await upgraded.close();
  });

  /// Takes away what version 6 added.
  void removeVersion6(sqlite.Database db) => db
    ..execute('DROP TABLE person')
    ..execute('DROP TABLE face')
    ..execute('DROP TABLE not_person')
    ..execute('DROP TABLE different_person')
    ..execute('ALTER TABLE photo DROP COLUMN face_state')
    ..execute('DELETE FROM _migrations WHERE id = 6');

  test('NFR-18 the library of 0.5.0 is upgraded, keeps its photos and has room for people', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    removeVersion8(old);
    removeVersion7(old);
    removeVersion6(old);
    old
      ..execute('''
        INSERT INTO photo (media_id, volume, path, folder, kind, modified, labels, label_state, seen)
        VALUES (7, 'primary', 'a.jpg', '', 0, 5, 'dog', 9, 1)''')
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final row = await upgraded.get('SELECT * FROM photo');
    expect((row['labels'], row['label_state'], row['face_state']), ('dog', 9, 0));
    for (final table in ['person', 'face', 'not_person', 'different_person']) {
      expect(await upgraded.getAll('SELECT * FROM $table'), isEmpty);
    }
    await upgraded.close();
  });

  /// Takes away what version 5 added.
  void removeVersion5(sqlite.Database db) => db
    ..execute('DROP INDEX photo_without_labels')
    ..execute('ALTER TABLE photo DROP COLUMN labels')
    ..execute('ALTER TABLE photo DROP COLUMN label_state')
    ..execute('DELETE FROM _migrations WHERE id = 5');

  test('NFR-18 the library of 0.1.14 is upgraded, keeps its photos and has room for labels', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    removeVersion8(old);
    removeVersion7(old);
    removeVersion6(old);
    removeVersion5(old);
    old
      ..execute('''
        INSERT INTO photo (media_id, volume, path, folder, kind, modified, town, address, seen)
        VALUES (7, 'primary', 'a.jpg', '', 0, 5, 3, 4, 1)''')
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final row = await upgraded.get('SELECT * FROM photo');
    expect((row['town'], row['address'], row['labels'], row['label_state']), (3, 4, null, 0));
    await upgraded.close();
  });

  /// Takes away what version 4 added.
  void removeVersion4(sqlite.Database db) => db
    ..execute('DROP TABLE address')
    ..execute('DROP INDEX photo_position')
    ..execute('DROP INDEX photo_without_town')
    ..execute('ALTER TABLE photo DROP COLUMN town')
    ..execute('ALTER TABLE photo DROP COLUMN address')
    ..execute('DELETE FROM _migrations WHERE id = 4');

  test('NFR-18 the library of 0.1.10 is upgraded, keeps its photos and has room for places', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    removeVersion8(old);
    removeVersion7(old);
    removeVersion6(old);
    removeVersion5(old);
    removeVersion4(old);
    old
      ..execute("INSERT INTO setting VALUES ('index.state', 'x')")
      ..execute('''
        INSERT INTO photo (media_id, volume, path, folder, kind, modified, latitude, longitude, seen)
        VALUES (7, 'primary', 'a.jpg', '', 0, 5, 43.3, 11.3, 1)''')
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final row = await upgraded.get('SELECT * FROM photo');
    expect((row['latitude'], row['town'], row['address']), (43.3, null, null));
    expect(await upgraded.getAll('SELECT * FROM address'), isEmpty);
    expect((await upgraded.get('SELECT value FROM setting'))['value'], 'x', reason: 'nothing is read again');
    await upgraded.close();
  });

  test('NFR-18 the library of 0.0.9 is upgraded, keeps its photos and reads the media index again', () async {
    final path = p.join(folder.path, 'old.db');
    await (await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'))).close();
    final old = sqlite.sqlite3.open(path);
    removeVersion9(old);
    removeVersion8(old);
    removeVersion7(old);
    removeVersion6(old);
    removeVersion5(old);
    removeVersion4(old);
    // What version 3 added is taken away again.
    old
      ..execute('DROP INDEX photo_bin')
      ..execute('ALTER TABLE photo DROP COLUMN origin')
      ..execute('ALTER TABLE photo DROP COLUMN expires')
      ..execute('DELETE FROM _migrations WHERE id = 3')
      ..execute("INSERT INTO setting VALUES ('index.state', 'x'), ('sort', 'y')")
      ..execute('''
        INSERT INTO photo (media_id, volume, path, folder, kind, modified, title, marks, known, metadata_read, seen)
        VALUES (7, 'primary', 'a.jpg', '', 0, 5, 'Rome', 1, 1, 1, 1)''')
      ..close();
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final row = await upgraded.get('SELECT * FROM photo');
    expect(
      (row['title'], row['marks'], row['metadata_read'], row['origin'], row['expires']),
      // Read again, as it may be a motion photo (VIE-35).
      ('Rome', 1, 0, null, null),
    );
    expect((await upgraded.getAll('SELECT key FROM setting')).map((row) => row['key']), ['sort']);
    await upgraded.close();
  });

  test('NFR-18 the library of the first versions is upgraded and read once more', () async {
    final path = p.join(folder.path, 'old.db');
    final old = sqlite.sqlite3.open(path)
      ..execute('CREATE TABLE _migrations (id INTEGER PRIMARY KEY, down_migrations TEXT)')
      ..execute('INSERT INTO _migrations VALUES (1, NULL)')
      ..execute('''
        CREATE TABLE photo (
          id INTEGER PRIMARY KEY AUTOINCREMENT, media_id INTEGER NOT NULL, volume TEXT NOT NULL,
          path TEXT NOT NULL COLLATE NOCASE, folder TEXT NOT NULL COLLATE NOCASE, kind INTEGER NOT NULL,
          mime_type TEXT, size INTEGER, width INTEGER, height INTEGER, duration INTEGER, modified INTEGER NOT NULL,
          index_taken INTEGER, taken INTEGER, latitude REAL, longitude REAL, rating INTEGER,
          metadata_read INTEGER NOT NULL DEFAULT 0, seen INTEGER NOT NULL, missing_since INTEGER,
          UNIQUE (volume, path))''')
      ..execute('CREATE TABLE setting (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID')
      ..execute("INSERT INTO setting VALUES ('sort', 'x')")
      ..execute('''
        INSERT INTO photo (media_id, volume, path, folder, kind, modified, taken, rating, metadata_read, seen)
        VALUES (7, 'primary', 'a.jpg', '', 0, 5, 1000, 3, 1, 1)''')
      ..close();
    expect(old, isNotNull);
    final upgraded = await openLibraryDatabase(path, onRebuilt: () => fail('not damaged'));
    final row = await upgraded.get('SELECT * FROM photo');
    expect((row['taken'], row['rating'], row['known'], row['metadata_read'], row['marks']), (1000, 3, 1, 0, 0));
    expect((row['origin'], row['expires']), (null, null));
    expect((await upgraded.get('SELECT count(*) AS n FROM photo_tag'))['n'], 0);
    expect((await upgraded.get('SELECT value FROM setting'))['value'], 'x');
    await upgraded.close();
  });

  test('EDT-14, LIB-17 values of other formats stay in the library, also after a rebuild', () async {
    await addFiles({
      'v.mp4': [1, 2, 3],
      'h.heic': List.filled(20, 0),
    });
    final date = DateTime.utc(2019, 5, 6);
    final report = await change([
      'v.mp4',
      'h.heic',
    ], MetadataChange(title: const TextChange('Sea'), date: SetDate(date), addedTags: const ['Rome']));
    expect((report.done, report.libraryOnly), (2, 2));
    expect(file('v.mp4').readAsBytesSync(), [1, 2, 3]);
    await photos.rebuild();
    for (final name in ['v.mp4', 'h.heic']) {
      final found = await details(name);
      expect((found.title, found.taken, found.tags.join()), ('Sea', date, 'Rome'), reason: name);
    }
  });

  test('BAK-19 the addresses of many photos come in the order asked for', () async {
    await addFiles({'a.jpg': _jpeg, 'b.jpg': _jpeg});
    final (a, b) = (await idOf('a.jpg'), await idOf('b.jpg'));
    final found = await photos.addressesOf([b, a]);
    expect([for (final address in found) address.uri], [(await photos.address(b)).uri, (await photos.address(a)).uri]);
    expect(photos.addressesOf([a, const PhotoId(999)]), throwsA(isA<PhotoUnavailable>()));
  });

  test('BAK-18 counts the photos whose entered data is not in the file, but not for a star alone', () async {
    await addFiles({
      'a.jpg': _jpeg,
      'v.mp4': [1, 2, 3],
      'w.mp4': [1, 2, 3],
      'h.heic': List.filled(20, 0),
    });
    final ids = [
      for (final name in ['a.jpg', 'v.mp4', 'w.mp4', 'h.heic']) await idOf(name),
    ];
    expect(await photos.incompleteCount(ids), 0);
    await change(['a.jpg', 'v.mp4'], const MetadataChange(title: TextChange('Sea')));
    await change(['w.mp4'], const MetadataChange(addedTags: [favoriteTag]));
    expect(await photos.incompleteCount(ids), 1);
    await change(['w.mp4'], const MetadataChange(addedTags: ['Rome']));
    await change(['h.heic'], MetadataChange(date: SetDate(DateTime.utc(2019, 5, 6))));
    expect(await photos.incompleteCount(ids), 3);
  });

  test('LIB-16 when another app writes the photo, its values win and tags of the library stay', () async {
    await addFiles({'a.jpg': _jpeg});
    await change([
      'a.jpg',
    ], const MetadataChange(title: TextChange('Mine'), rating: (stars: 2), addedTags: ['Rome', 'Sea']));
    // Another app replaces the file: other stars, one tag, no title.
    final other = rewriteMetadata(
      MemoryByteSource(_jpeg),
      const MetadataChange(rating: (stars: 5), addedTags: ['Summer']),
      known: const PhotoMetadata(),
    );
    file('a.jpg').writeAsBytesSync([
      for (final part in other?.parts ?? const <FilePart>[])
        ...switch (part) {
          NewPart(:final bytes) => bytes,
          OldPart(:final offset, :final length) => _jpeg.sublist(offset, offset + length),
        },
    ]);
    fillIndex();
    await updater.update();
    final found = await details('a.jpg');
    expect((found.title, found.rating), ('Mine', 5));
    expect(found.tags.toSet(), {'Summer', 'Rome', 'Sea'});
  });

  test('EDT-16, OPS-14 a damaged file stays as it is and is named with the reason', () async {
    final damaged = [..._jpeg.take(2), 0xFF, 0xE1, 0xFF, 0xFF, 1, 2, 3, 4, 5, 6, 7];
    await addFiles({'a.jpg': _jpeg, 'bad.jpg': damaged, 'gone.jpg': _jpeg});
    file('gone.jpg').deleteSync();
    final report = await change(['bad.jpg', 'gone.jpg', 'a.jpg'], favourite);
    expect((report.done, report.total), (1, 3));
    expect(
      [for (final failure in report.failures) (failure.name, failure.reason)],
      [('DCIM/Camera/bad.jpg', FailureReason.damaged), ('DCIM/Camera/gone.jpg', FailureReason.missing)],
    );
    expect(file('bad.jpg').readAsBytesSync(), damaged);
    expect(file('a.jpg').parent.listSync(), hasLength(2));
    // The library does not claim what the photo does not say.
    expect((await photos.marks()).keys, [await idOf('a.jpg')]);
  });

  test('OPS-13 cancelling stops between two files, TAG-4 other tags stay', () async {
    await addFiles({'a.jpg': _jpeg, 'b.jpg': _jpeg, 'c.jpg': _jpeg});
    await change(['a.jpg'], const MetadataChange(addedTags: ['Rome', 'Sea']));
    final progress = <int>[];
    final report = await photos.changeMetadata(
      [await idOf('a.jpg'), await idOf('b.jpg'), await idOf('c.jpg')],
      const MetadataChange(addedTags: ['Summer'], removedTags: ['rome']),
      onProgress: progress.add,
      isCancelled: () => progress.length == 2,
    );
    expect((report.done, report.total, progress.join()), (2, 3, '12'));
    expect((await details('a.jpg')).tags.toSet(), {'Sea', 'Summer'});
    expect((await details('c.jpg')).tags, isEmpty);
    expect(await photos.tagCounts(), {'Sea': 1, 'Summer': 2});
    expect(await photos.tagCounts(ids: [await idOf('b.jpg')]), {'Summer': 1});
    expect(await photos.photosWithTag('SUMMER'), hasLength(2));
  });

  test('COL-6 favourites and tagged photos are albums', () async {
    await addFiles({
      'a.jpg': _jpeg,
      'b.jpg': _jpeg,
      'v.mp4': [1],
    });
    expect((await photos.tagContents()).favourites.images, 0);
    await change(['a.jpg', 'v.mp4'], favourite);
    await change(['a.jpg', 'b.jpg'], const MetadataChange(addedTags: ['Rome']));
    final contents = await photos.tagContents();
    expect((contents.favourites.images, contents.favourites.videos), (1, 1));
    expect((contents.tagged.images, contents.tagged.videos), (2, 0));
    Future<List<int>> shown(FixedAlbum album) async =>
        (await photos.photos(AlbumPhotos(FixedAlbumId(album)), SortOrder.initial)).ids;
    expect(
      await shown(FixedAlbum.favourites),
      unorderedEquals([(await idOf('a.jpg')).value, (await idOf('v.mp4')).value]),
    );
    expect(await shown(FixedAlbum.tagged), hasLength(2));
    // Hidden photos are neither shown nor counted (LIB-21).
    photos.options = photos.options.withVideos(shown: false);
    expect((await photos.tagContents()).favourites.videos, 0);
  });

  test('EDT-11 finds files that cannot be written, and changes nothing', () async {
    await addFiles({
      'a.jpg': _jpeg,
      'gone.jpg': _jpeg,
      'v.mp4': [1],
    });
    file('gone.jpg').deleteSync();
    final failures = await photos.checkWritable([
      for (final name in ['a.jpg', 'gone.jpg', 'v.mp4']) await idOf(name),
    ]);
    expect([for (final failure in failures) failure.name], ['DCIM/Camera/gone.jpg']);
    expect(file('a.jpg').readAsBytesSync(), _jpeg);
    expect(file('a.jpg').parent.listSync(), hasLength(2));
  });
}
