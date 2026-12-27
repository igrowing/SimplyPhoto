import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:sqlite_async/sqlite_async.dart';

import '../fakes.dart';

const _trip = PhotoFolder(volume: 'primary', path: 'Pictures/Trip', count: 0);
const _card = PhotoFolder(volume: '1234-ABCD', path: 'Pictures', count: 0);
const _everything = AlbumPhotos(FixedAlbumId(FixedAlbum.everything));
const _bin = AlbumPhotos(FixedAlbumId(FixedAlbum.recycleBin));

void main() {
  late Directory folder;
  late Directory root;
  late Directory card;
  late SqliteDatabase db;
  late FakeIndex index;
  late LibraryUpdater updater;
  late LibraryRepository photos;
  late DateTime now;
  var mediaIds = <String, int>{};

  final date = DateTime(2024, 3, 4, 5, 6, 7);

  File file(String path) => File(p.join(root.path, path));

  /// The index lists what is on the disk, as after a scan. Files keep their ids.
  void fillIndex({bool hasExpiry = true}) {
    index.rows = [];
    for (final MapEntry(key: volume, value: base) in {'primary': root, '1234-ABCD': card}.entries) {
      for (final file in base.listSync(recursive: true).whereType<File>()) {
        final path = p.split(p.relative(file.path, from: base.path)).join('/');
        final binned = binnedFileOf(path);
        if (path.startsWith(ownBinFolder) || kindOfFile(path) == null || binned == null && isServingFile(path)) {
          continue;
        }
        final id = mediaIds.putIfAbsent('$volume:${binned?.origin ?? path}', () => mediaIds.length + 1);
        final row = mediaRow(
          id,
          path,
          size: file.lengthSync(),
          modified: file.lastModifiedSync().millisecondsSinceEpoch ~/ 1000,
          isVideo: path.endsWith('mp4'),
          mimeType: path.endsWith('mp4') ? 'video/mp4' : 'image/jpeg',
          expires: hasExpiry ? binned?.expires : null,
        );
        index.rows.add(
          MediaRow(
            mediaId: row.mediaId,
            volume: volume,
            path: path,
            isVideo: row.isVideo,
            mimeType: row.mimeType,
            size: row.size,
            width: 4,
            height: 3,
            modified: row.modified,
            taken: null,
            duration: null,
            expires: row.expires,
          ),
        );
      }
    }
  }

  Future<void> start(RecycleBin bin) async {
    updater = LibraryUpdater(db: db, index: index, access: FakeAccess(fullAccess), bin: bin);
    photos = LibraryRepository(db: db, index: index, updater: updater, recycleBin: bin, now: () => now);
  }

  /// Creates files whose content is their name. Videos keep their metadata in the library only.
  Future<void> add(List<String> paths) async {
    for (final path in paths) {
      await file(path).create(recursive: true);
      await file(path).writeAsString(path);
      await file(path).setLastModified(date);
    }
    fillIndex();
    await updater.update();
  }

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('simplyphoto_test');
    root = await Directory(p.join(folder.path, 'root')).create();
    card = await Directory(p.join(folder.path, 'card')).create();
    db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
    index = FakeIndex()..roots = {'primary': root.path, '1234-ABCD': card.path};
    index.onScan = fillIndex;
    mediaIds = {};
    now = DateTime(2026, 12, 1);
    await start(OwnRecycleBin(now: () => now));
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  Future<PhotoId> idOf(String path) async {
    final row = await db.getOptional('SELECT id FROM photo WHERE path = ? AND missing_since IS NULL', [path]);
    return row == null ? fail('$path is not in the library') : PhotoId(row['id'] as int);
  }

  Future<List<String>> shown([PhotoSource source = _everything]) async => [
    for (final id in (await photos.photos(source, SortOrder.initial)).ids)
      if (await photos.details(PhotoId(id)) case final details?) '${details.folder}/${details.name}',
  ]..sort();

  Future<void> tag(String path) async => photos.changeMetadata([
    await idOf(path),
  ], const MetadataChange(addedTags: ['Rome', 'favorite'], title: TextChange('Sea')));

  Future<void> expectTagged(PhotoId id) async {
    final details = await photos.details(id);
    expect(
      [details?.tags, details?.title],
      [
        ['favorite', 'Rome'],
        'Sea',
      ],
    );
  }

  test('OPS-3, OPS-4, OPS-7 copies get a free name, the date and all that is known', () async {
    await add(['DCIM/Camera/v.mp4', 'Pictures/Trip/v.mp4']);
    await tag('DCIM/Camera/v.mp4');
    final id = await idOf('DCIM/Camera/v.mp4');
    await db.execute("UPDATE photo SET labels = 'dog', label_state = 9 WHERE id = ?", [id.value]);
    // Nothing is known of the copies by the index yet.
    index.onScan = null;
    for (var i = 0; i < 2; i++) {
      final report = await photos.copyPhotos([id], _trip);
      expect((report.done, report.failures.length), (1, 0));
    }
    expect(await shown(), [
      'DCIM/Camera/v.mp4',
      'Pictures/Trip/v(1).mp4',
      'Pictures/Trip/v(2).mp4',
      'Pictures/Trip/v.mp4',
    ]);
    expect(file('Pictures/Trip/v.mp4').readAsStringSync(), 'Pictures/Trip/v.mp4');
    expect(file('Pictures/Trip/v(1).mp4').readAsStringSync(), 'DCIM/Camera/v.mp4');
    expect(file('Pictures/Trip/v(1).mp4').lastModifiedSync(), date);
    await expectTagged(await idOf('Pictures/Trip/v(1).mp4'));
    // AUT-16: a copy is not recognized again.
    expect((await db.get("SELECT count(*) AS n FROM photo WHERE labels = 'dog' AND label_state = 9"))['n'], 3);
    // They stay although the index does not list them yet, and keep their id when it does.
    final copy = await idOf('Pictures/Trip/v(2).mp4');
    await updater.update();
    expect(await idOf('Pictures/Trip/v(2).mp4'), copy);
    fillIndex();
    await updater.update();
    expect(await idOf('Pictures/Trip/v(2).mp4'), copy);
    await expectTagged(copy);
  });

  test('OPS-5, OPS-7, LIB-17 a moved photo keeps its id and all that is known', () async {
    await add(['DCIM/Camera/v.mp4', 'DCIM/Camera/w.mp4']);
    await tag('DCIM/Camera/v.mp4');
    final id = await idOf('DCIM/Camera/v.mp4');
    final report = await photos.movePhotos([id], _trip);
    expect((report.done, report.total), (1, 1));
    expect(await shown(), ['DCIM/Camera/w.mp4', 'Pictures/Trip/v.mp4']);
    expect(file('DCIM/Camera/v.mp4').existsSync(), isFalse);
    expect(await idOf('Pictures/Trip/v.mp4'), id);
    await updater.update();
    expect(await idOf('Pictures/Trip/v.mp4'), id);
    await expectTagged(id);
    // To the other volume.
    await photos.movePhotos([id], _card);
    expect(File(p.join(card.path, 'Pictures', 'v.mp4')).lastModifiedSync(), date);
    expect(file('Pictures/Trip/v.mp4').existsSync(), isFalse);
    await updater.update();
    expect((await photos.details(id))?.folder, 'Pictures');
    await expectTagged(id);
  });

  test('OPS-16 copying, moving and deleting work while the library reads the photos', () async {
    await add([for (var i = 0; i < 600; i++) 'DCIM/Camera/$i.jpg']);
    final [a, b, c] = [for (final name in 'abc'.split('')) 'DCIM/Camera/$name.mp4'];
    await add([a, b, c]);
    final ids = [
      for (final path in [a, b, c]) await idOf(path),
    ];
    Future<void> whileReading(Future<ChangeReport> Function() work) async {
      final reading = photos.rebuild();
      while (!photos.isReading) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final report = await work();
      expect((report.done, report.failures.length), (1, 0));
      await reading;
    }

    await whileReading(() => photos.copyPhotos([ids[0]], _trip));
    await whileReading(() => photos.movePhotos([ids[1]], _trip));
    await whileReading(() => photos.deletePhotos([ids[2]]));
    await updater.update();
    final now = await shown();
    expect(now, hasLength(603));
    expect(now.where((path) => path.endsWith('mp4')), [a, 'Pictures/Trip/a.mp4', 'Pictures/Trip/b.mp4']);
    expect(await shown(_bin), hasLength(1));
  });

  test('moving a photo into the folder it is in changes nothing', () async {
    await add(['Pictures/Trip/a.jpg']);
    final report = await photos.movePhotos([await idOf('Pictures/Trip/a.jpg')], _trip);
    expect(report.done, 1);
    expect(await shown(), ['Pictures/Trip/a.jpg']);
  });

  test('OPS-24 photos moved into a folder with .nomedia vanish and keep their tags', () async {
    await add(['DCIM/Camera/v.mp4']);
    await tag('DCIM/Camera/v.mp4');
    final id = await idOf('DCIM/Camera/v.mp4');
    await file('Pictures/Trip/.nomedia').create(recursive: true);
    index.onScan = () => index.rows = [];
    expect(await photos.isHiddenFolder(_trip), isTrue);
    expect((await photos.movePhotos([id], _trip)).done, 1);
    await updater.update();
    expect(await shown(), isEmpty);
    expect(await photos.isListed(id), isFalse);
    expect(file('Pictures/Trip/v.mp4').existsSync(), isTrue);
    fillIndex();
    await updater.update();
    expect(await idOf('Pictures/Trip/v.mp4'), id);
    await expectTagged(id);
  });

  test('VIE-15 rename: a taken name is refused, the same one changes nothing', () async {
    await add(['DCIM/Camera/v.mp4', 'DCIM/Camera/w.mp4']);
    await tag('DCIM/Camera/v.mp4');
    final id = await idOf('DCIM/Camera/v.mp4');
    Matcher refuses(FolderProblem problem) =>
        throwsA(isA<FolderException>().having((e) => e.problem, 'problem', problem));
    await expectLater(photos.renamePhoto(id, 'w'), refuses(FolderProblem.exists));
    await expectLater(photos.renamePhoto(id, 'a/b'), refuses(FolderProblem.name));
    await photos.renamePhoto(id, 'v');
    expect(await shown(), ['DCIM/Camera/v.mp4', 'DCIM/Camera/w.mp4']);
    await photos.renamePhoto(id, 'Beach');
    expect(await shown(), ['DCIM/Camera/Beach.mp4', 'DCIM/Camera/w.mp4']);
    await photos.renamePhoto(id, 'beach');
    await updater.update();
    expect(await idOf('DCIM/Camera/beach.mp4'), id);
    await expectTagged(id);
  });

  group('the own bin', () {
    test('OPS-8, OPS-9, OPS-19 a deleted photo is nowhere but in the bin, and comes back as it was', () async {
      await add(['Pictures/Trip/v.mp4', 'Pictures/Trip/a.jpg']);
      await tag('Pictures/Trip/v.mp4');
      final id = await idOf('Pictures/Trip/v.mp4');
      expect((await photos.deletePhotos([id])).done, 1);
      Future<void> expectBinned() async {
        expect(await shown(), ['Pictures/Trip/a.jpg']);
        expect(await shown(_bin), ['Pictures/Trip/v.mp4']);
        expect(await photos.tagCounts(), isEmpty);
        expect(await photos.photosWithTag('Rome'), isEmpty);
        expect(await photos.countOf(const PhotoFilter(words: 'Sea')), 0);
        expect((await photos.folders()).single.count, 1);
        expect((await photos.binContent()).videos, 1);
        expect(await photos.binExpiries(), {id: now.millisecondsSinceEpoch ~/ 1000 + 30 * 86400});
      }

      await expectBinned();
      expect(file('Pictures/Trip/v.mp4').existsSync(), isFalse);
      expect(file('.SimplyPhoto/.nomedia').existsSync(), isTrue);
      expect(Uri.parse((await photos.address(id)).uri).scheme, 'file');
      await updater.update();
      await expectBinned();
      // A new photo of the same name is another photo.
      await add(['Pictures/Trip/v.mp4']);
      expect(await idOf('Pictures/Trip/v.mp4'), isNot(id));
      expect((await photos.restorePhotos([id])).done, 1);
      expect(await shown(), ['Pictures/Trip/a.jpg', 'Pictures/Trip/v(1).mp4', 'Pictures/Trip/v.mp4']);
      expect(await idOf('Pictures/Trip/v(1).mp4'), id);
      expect(file('Pictures/Trip/v(1).mp4').lastModifiedSync(), date);
      await updater.update();
      await expectTagged(id);
      expect(Directory(p.join(root.path, ownBinFolder)).listSync(), isEmpty);
    });

    test('OPS-9 a deleted video stays deleted while the index still lists its old place', () async {
      await add(['Pictures/Trip/v.mp4', 'Pictures/Trip/w.mp4']);
      final id = await idOf('Pictures/Trip/v.mp4');
      index.onScan = null;
      expect((await photos.deletePhotos([id])).done, 1);
      await updater.update();
      expect(await shown(), ['Pictures/Trip/w.mp4']);
      expect((await photos.binExpiries()).keys, [id]);
    });

    test('OPS-19 a missing folder is created again', () async {
      await add(['Pictures/Trip/a.jpg']);
      final id = await idOf('Pictures/Trip/a.jpg');
      await photos.deletePhotos([id]);
      expect(await photos.removeEmptyFolder(_trip), isTrue);
      await photos.restorePhotos([id]);
      expect(file('Pictures/Trip/a.jpg').existsSync(), isTrue);
    });

    test('ALB-8 the last deleted photo comes first', () async {
      await add(['a.jpg', 'b.jpg', 'c.jpg']);
      final ids = [for (final name in 'bac'.split('')) await idOf('$name.jpg')];
      for (final id in ids) {
        now = now.add(const Duration(hours: 1));
        await photos.deletePhotos([id]);
      }
      expect((await photos.photos(_bin, SortOrder.initial)).ids, ids.reversed);
    });

    test('OPS-20 deleting for good works only for photos in the bin', () async {
      await add(['a.jpg', 'b.jpg']);
      final (a, b) = (await idOf('a.jpg'), await idOf('b.jpg'));
      await photos.deletePhotos([a]);
      final report = await photos.erasePhotos([a, b]);
      expect((report.done, report.failures.length), (1, 1));
      expect(await shown(), ['/b.jpg']);
      expect(await shown(_bin), isEmpty);
      expect(root.listSync(recursive: true).whereType<File>().map((f) => p.basename(f.path)), {'b.jpg', '.nomedia'});
    });

    test('OPS-18 after 30 days a photo is deleted for good, checked once a day', () async {
      await add(['a.jpg', 'b.jpg']);
      await photos.deletePhotos([await idOf('a.jpg')]);
      now = now.add(const Duration(days: 29, hours: 23));
      await photos.deletePhotos([await idOf('b.jpg')]);
      await photos.cleanRecycleBin();
      expect(await shown(_bin), hasLength(2));
      now = now.add(const Duration(hours: 2));
      await photos.cleanRecycleBin();
      expect(await shown(_bin), hasLength(2), reason: 'checked today already');
      now = now.add(const Duration(days: 1));
      await photos.cleanRecycleBin();
      expect(await shown(_bin), ['/b.jpg']);
    });

    test('the bin is found again after the library was lost', () async {
      await add(['Pictures/Trip/a.jpg']);
      await photos.deletePhotos([await idOf('Pictures/Trip/a.jpg')]);
      await db.execute('DELETE FROM photo');
      await updater.update();
      expect(await shown(_bin), ['Pictures/Trip/a.jpg']);
    });

    test('LIB-17 a photo keeps its tags if the app is killed while it is deleted', () async {
      await add(['v.mp4']);
      await tag('v.mp4');
      final id = await idOf('v.mp4');
      // The file is in the bin, the library does not know it yet.
      await OwnRecycleBin(now: () => now).put(uri: '', root: root.path, path: 'v.mp4');
      fillIndex();
      await updater.update();
      expect(await shown(_bin), ['/v.mp4']);
      await photos.restorePhotos([id]);
      await expectTagged(id);
    });
  });

  group('LIB-9 the index still lists a file that is gone', () {
    test('it is not shown, and is known again when it returns', () async {
      await add(['Pictures/Trip/a.mp4', 'Pictures/Trip/b.mp4']);
      await tag('Pictures/Trip/a.mp4');
      final id = await idOf('Pictures/Trip/a.mp4');
      final away = await file('Pictures/Trip/a.mp4').rename(p.join(folder.path, 'a.mp4'));
      await updater.update();
      expect(await shown(), ['Pictures/Trip/b.mp4']);
      await away.rename(file('Pictures/Trip/a.mp4').path);
      await updater.update();
      expect(await idOf('Pictures/Trip/a.mp4'), id);
      await expectTagged(id);
    });

    test('it vanishes when the user deletes it, and leaves nothing in the bin', () async {
      await add(['Pictures/Trip/a.mp4', 'Pictures/Trip/b.mp4']);
      final id = await idOf('Pictures/Trip/a.mp4');
      await file('Pictures/Trip/a.mp4').delete();
      final report = await photos.deletePhotos([id]);
      expect((report.done, report.failures.single.reason), (0, FailureReason.missing));
      await updater.update();
      expect(await shown(), ['Pictures/Trip/b.mp4']);
      expect(await shown(_bin), isEmpty);
      expect(Directory(p.join(root.path, '.SimplyPhoto', 'bin')).listSync(), isEmpty);
    });

    test('PRM-6 nothing is concluded while the storage itself cannot be found', () async {
      await add(['a.mp4']);
      await root.rename(p.join(folder.path, 'away'));
      await updater.update();
      expect(await shown(), ['/a.mp4']);
    });
  });

  group('the bin of the system', () {
    setUp(() async {
      await photos.dispose();
      await updater.dispose();
      await start(SystemRecycleBin(index));
      index.onTrash = (uri) async {
        final id = int.parse(uri.split('/').last);
        final path = index.rows.firstWhere((row) => row.mediaId == id).path;
        final seconds = now.millisecondsSinceEpoch ~/ 1000 + 30 * 86400;
        final target = p.posix.join(p.posix.dirname(path), '.trashed-$seconds-${p.posix.basename(path)}');
        await file(path).rename(file(target).path);
        return p.posix.join(root.path, target);
      };
    });

    test('OPS-9, OPS-19 delete and restore', () async {
      await add(['Pictures/Trip/v.mp4']);
      await tag('Pictures/Trip/v.mp4');
      final id = await idOf('Pictures/Trip/v.mp4');
      expect((await photos.deletePhotos([id])).done, 1);
      fillIndex();
      await updater.update();
      expect(await shown(), isEmpty);
      expect(await shown(_bin), ['Pictures/Trip/v.mp4']);
      expect((await photos.binExpiries()).keys, [id]);
      await photos.restorePhotos([id]);
      await updater.update();
      expect(await idOf('Pictures/Trip/v.mp4'), id);
      await expectTagged(id);
    });

    test('OPS-9 a deleted video stays deleted while the index still lists its old place', () async {
      await add(['Pictures/Trip/v.mp4', 'Pictures/Trip/w.mp4']);
      final id = await idOf('Pictures/Trip/v.mp4');
      // The index does not follow, as when it was read before the video was deleted.
      expect((await photos.deletePhotos([id])).done, 1);
      await updater.update();
      expect(await shown(), ['Pictures/Trip/w.mp4']);
      expect((await photos.binExpiries()).keys, [id]);
      fillIndex();
      await updater.update();
      expect(await shown(), ['Pictures/Trip/w.mp4']);
      expect((await photos.binExpiries()).keys, [id]);
    });

    test('OPS-9 a deleted video stays deleted if the index does not say when it expires', () async {
      await add(['Pictures/Trip/v.mp4', 'Pictures/Trip/w.mp4']);
      final id = await idOf('Pictures/Trip/v.mp4');
      await photos.deletePhotos([id]);
      fillIndex(hasExpiry: false);
      await updater.update();
      expect(await shown(), ['Pictures/Trip/w.mp4']);
      expect(await photos.binExpiries(), {id: now.millisecondsSinceEpoch ~/ 1000 + 30 * 86400});
    });

    test('OPS-22 a photo that cannot go into the bin stays where it is', () async {
      await add(['a.jpg']);
      index.onTrash = null;
      final report = await photos.deletePhotos([await idOf('a.jpg')]);
      expect((report.done, report.failures.single.reason), (0, FailureReason.other));
      expect(file('a.jpg').existsSync(), isTrue);
      expect(await shown(), ['/a.jpg']);
    });

    test('LIB-17 a photo another app deletes and restores keeps its tags', () async {
      await add(['Pictures/v.mp4']);
      await tag('Pictures/v.mp4');
      final id = await idOf('Pictures/v.mp4');
      final trashed = file('Pictures/.trashed-1900000000-v.mp4');
      await file('Pictures/v.mp4').rename(trashed.path);
      fillIndex();
      await updater.update();
      expect((await photos.binExpiries())[id], 1900000000);
      expect(await shown(), isEmpty);
      await trashed.rename(file('Pictures/v.mp4').path);
      fillIndex();
      await updater.update();
      expect(await idOf('Pictures/v.mp4'), id);
      expect(await shown(_bin), isEmpty);
      await expectTagged(id);
    });
  });

  group('31: the app is killed', () {
    Future<void> note(PhotoId id, String from, String to, {bool isCopy = false}) => db.execute(
      "INSERT INTO setting VALUES ('files.transfer', ?)",
      ['[${id.value},$isCopy,"primary","$from","primary","$to",null]'],
    );

    test('during a copy: the unfinished file goes, the original stays', () async {
      await add(['a.mp4']);
      await note(await idOf('a.mp4'), 'a.mp4', 'Pictures/a.mp4');
      await file('Pictures/.a.mp4.tmp').create(recursive: true);
      await photos.finishInterrupted();
      await updater.update();
      expect(root.listSync(recursive: true).whereType<File>().map((f) => p.basename(f.path)), ['a.mp4']);
      expect(await shown(), ['/a.mp4']);
    });

    test('before the original was deleted: the move is completed', () async {
      await add(['a.mp4']);
      await tag('a.mp4');
      final id = await idOf('a.mp4');
      await note(id, 'a.mp4', 'Pictures/a.mp4');
      await file('Pictures').parent.create(recursive: true);
      await Directory(p.join(root.path, 'Pictures')).create();
      await file('a.mp4').copy(file('Pictures/a.mp4').path);
      await photos.finishInterrupted();
      fillIndex();
      await updater.update();
      expect(await shown(), ['Pictures/a.mp4']);
      expect(file('a.mp4').existsSync(), isFalse);
      await expectTagged(id);
    });

    test('a file that is not the same is never deleted', () async {
      await add(['a.mp4', 'Pictures/a.mp4']);
      await note(await idOf('a.mp4'), 'a.mp4', 'Pictures/a.mp4');
      await photos.finishInterrupted();
      expect(await shown(), ['/a.mp4', 'Pictures/a.mp4']);
      expect(file('a.mp4').existsSync(), isTrue);
    });

    test('after a rename, before the library knew', () async {
      await add(['a.mp4']);
      await tag('a.mp4');
      final id = await idOf('a.mp4');
      await note(id, 'a.mp4', 'b.mp4');
      await file('a.mp4').rename(file('b.mp4').path);
      await photos.finishInterrupted();
      expect(await idOf('b.mp4'), id);
      await expectTagged(id);
    });
  });

  test('OPS-13 cancelling stops between two files', () async {
    await add(['a.jpg', 'b.jpg', 'c.jpg']);
    final ids = [for (final name in 'abc'.split('')) await idOf('$name.jpg')];
    var done = 0;
    final report = await photos.movePhotos(
      ids,
      _trip,
      onProgress: (count) => done = count,
      isCancelled: () => done == 2,
    );
    expect((report.done, report.total, report.failures.length), (2, 3, 0));
    expect(await shown(), ['/c.jpg', 'Pictures/Trip/a.jpg', 'Pictures/Trip/b.jpg']);
  });

  test('FOL-6, FOL-8 all folders of the device, with the hidden ones marked', () async {
    await add(['DCIM/Camera/a.jpg', 'Pictures/Trip/b.jpg']);
    for (final path in [
      'Pictures/Empty/x',
      'Pictures/Secret/.nomedia',
      'Pictures/Secret/Below/x',
      'DCIM/.thumbnails/x',
    ]) {
      await file(path).create(recursive: true);
    }
    photos.options = const LibraryOptions().withHidden(const FolderAlbumId(_trip), isHidden: true);
    final found = {
      for (final DeviceFolder(:folder, :mark) in await photos.deviceFolders())
        if (folder.isInternal) folder.path: (folder.count, mark),
    };
    expect(found, {
      '': (0, FolderMark.visible),
      'DCIM': (0, FolderMark.visible),
      'DCIM/Camera': (1, FolderMark.visible),
      'Pictures': (0, FolderMark.visible),
      'Pictures/Trip': (1, FolderMark.hides),
      'Pictures/Empty': (0, FolderMark.visible),
      'Pictures/Secret': (0, FolderMark.hides),
      'Pictures/Secret/Below': (0, FolderMark.hidden),
    });
    expect((await photos.createFolder('New', parent: _trip)).path, 'Pictures/Trip/New');
    expect(await photos.checkFolder(_trip), isNull);
    expect(await photos.checkFolder(const PhotoFolder(volume: 'primary', path: 'gone', count: 0)), isNotNull);
  });
}
