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
  late LibraryUpdater updater;
  late LibraryRepository photos;
  final files = <String, PhotoMetadata>{};

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('simplyphoto_test');
    db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
    index = FakeIndex()..roots = {'primary': folder.path.replaceAll(r'\', '/')};
    files.clear();
    updater = LibraryUpdater(
      findMissing: nothingMissing,
      bin: const OwnRecycleBin(),
      db: db,
      index: index,
      access: FakeAccess(fullAccess),
      readFiles: (paths) async => [
        for (final path in paths) MetadataFound(files[p.posix.basename(path)] ?? const PhotoMetadata()),
      ],
    );
    photos = LibraryRepository(db: db, index: index, updater: updater, recycleBin: const OwnRecycleBin());
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  /// Names of the photos that fit, in the order of their names.
  Future<String> found(PhotoFilter filter) async {
    final list = await photos.photos(FilteredPhotos(filter), const SortOrder(SortField.name, descending: false));
    expect(await photos.countOf(filter), list.length);
    final names = [
      for (var i = 0; i < list.length; i++)
        switch (await photos.sortValue(list[i].id, SortField.name)) {
          NameValue(:final name) => p.posix.basenameWithoutExtension(name),
          _ => '?',
        },
    ]..sort();
    return names.join(' ');
  }

  test('SEA-2 all words must occur, in tags, folder, file name, title or description', () async {
    index.rows = [
      mediaRow(1, 'Pictures/Italy/a dog.jpg'),
      mediaRow(2, 'Pictures/Italy/b.jpg'),
      mediaRow(3, 'Pictures/c.jpg'),
      mediaRow(4, 'Pictures/d.jpg'),
    ];
    files['b.jpg'] = const PhotoMetadata(tags: ['Hot Dogs']);
    files['c.jpg'] = const PhotoMetadata(title: 'Dog in ITALY');
    files['d.jpg'] = const PhotoMetadata(description: 'Мой ПЁС');
    await updater.update();
    expect(await found(const PhotoFilter(words: 'dog italy')), 'a dog b c');
    expect(await found(const PhotoFilter(words: ' DOG  hot ')), 'b');
    expect(await found(const PhotoFilter(words: 'пёс')), 'd');
    expect(await found(const PhotoFilter(words: 'dog cat')), '');
    expect(await found(const PhotoFilter()), 'a dog b c d');
  });

  test('SEA-1, COL-13 hidden albums are in no search, filter or word', () async {
    index.rows = [mediaRow(1, 'Pictures/Secret/dog.jpg'), mediaRow(2, 'Pictures/Open/dog.jpg')];
    await updater.update();
    photos.options = const LibraryOptions().withHidden(
      const FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Secret', count: 0)),
      isHidden: true,
    );
    expect(await photos.countOf(const PhotoFilter(words: 'dog')), 1);
    expect(await photos.countOf(const PhotoFilter(place: 'Secret')), 0);
    expect(
      [for (final word in await photos.searchWords()) '${word.text} ${word.count}'],
      ['dog 1', 'Open 1', 'Pictures 1'],
    );
  });

  test('SEA-5 the words of the library with their numbers, tags first', () async {
    index.rows = [mediaRow(1, 'Pictures/Rome/a.jpg'), mediaRow(2, 'Pictures/Rome/IMG_1.jpg')];
    files['a.jpg'] = const PhotoMetadata(tags: ['New York', 'favorite']);
    await updater.update();
    expect(
      [for (final word in await photos.searchWords()) (word.text, word.count, word.isTag)],
      [('New York', 1, true), ('Pictures', 2, false), ('Rome', 2, false)],
    );
  });

  test('FIL-10 the name of an album covers that album only, anything else a part of the path', () async {
    index.rows = [
      mediaRow(1, 'Pictures/Pets/a.jpg'),
      mediaRow(2, 'Pictures/Pets/Birds/b.jpg'),
      mediaRow(3, 'Download/pets/c.jpg'),
      mediaRow(4, 'Pictures/My Pets/d.jpg'),
      mediaRow(5, 'Pictures/WhatsApp/x/e.jpg'),
      mediaRow(6, 'WhatsApp/Media/WhatsApp Images/f.jpg'),
    ];
    await updater.update();
    expect(await found(const PhotoFilter(place: 'PETS')), 'a c');
    const chosen = FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 0));
    expect(await found(const PhotoFilter(place: 'Pets', album: chosen)), 'a');
    expect(await found(const PhotoFilter(place: 'pet')), 'a b c d');
    expect(await found(const PhotoFilter(place: '/Pictures/Pets/')), 'a b');
    expect(await found(const PhotoFilter(place: 'pictures%birds')), 'b');
    expect(await found(const PhotoFilter(place: 'whatsapp')), 'f');
    expect(await found(const PhotoFilter(album: FixedAlbumId(FixedAlbum.allVideos))), '');
  });

  test('14.1 tags included and excluded, and without tags', () async {
    index.rows = [for (final (i, name) in 'abcde'.split('').indexed) mediaRow(i + 1, 'Pictures/$name.jpg')];
    files['a.jpg'] = const PhotoMetadata(tags: ['Cat', 'Dog']);
    files['b.jpg'] = const PhotoMetadata(tags: ['Cat']);
    files['c.jpg'] = const PhotoMetadata(tags: ['favorite']);
    files['d.jpg'] = const PhotoMetadata(tags: ['Dog', 'favorite']);
    await updater.update();
    expect(await found(const PhotoFilter(withTags: ['cat'])), 'a b');
    expect(await found(const PhotoFilter(withTags: ['cat', 'dog'])), 'a');
    expect(await found(const PhotoFilter(withoutTags: ['cat', 'favorite'])), 'e');
    expect(await found(const PhotoFilter(isUntagged: true)), 'e', reason: 'a favourite is not without tags');
    expect(await found(const PhotoFilter(isUntagged: true, withTags: ['cat', 'dog'])), 'a e');
  });

  test('FIL-2 both days of a range are included completely', () async {
    int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
    index.rows = [
      mediaRow(1, 'Pictures/before.jpg', modified: seconds(DateTime(2024, 4, 30, 23, 59, 59))),
      mediaRow(2, 'Pictures/first.jpg', modified: seconds(DateTime(2024, 5))),
      mediaRow(3, 'Pictures/last.jpg', modified: seconds(DateTime(2024, 5, 1, 23, 59, 59))),
      mediaRow(4, 'Pictures/next.jpg', modified: seconds(DateTime(2024, 5, 2))),
      mediaRow(5, 'Pictures/undated.jpg', modified: seconds(DateTime(2030))),
    ];
    files['before.jpg'] = PhotoMetadata(taken: DateTime.utc(2024, 4, 30, 23, 59, 59));
    files['first.jpg'] = PhotoMetadata(taken: DateTime.utc(2024, 5));
    files['last.jpg'] = PhotoMetadata(taken: DateTime.utc(2024, 5, 1, 23, 59, 59));
    files['next.jpg'] = PhotoMetadata(taken: DateTime.utc(2024, 5, 2));
    await updater.update();
    final day = DateTime.utc(2024, 5);
    final range = DayRange(from: day, to: day);
    expect(await found(PhotoFilter(taken: range)), 'first last');
    expect(await found(PhotoFilter(modified: range)), 'first last');
    expect(await found(PhotoFilter(taken: DayRange(from: day))), 'first last next');
    expect(await found(PhotoFilter(modified: DayRange(to: day))), 'before first last');
    expect((await photos.days(byTaken: true))[day], 2);
    expect((await photos.days(byTaken: false))[day], 2);
    expect(await photos.days(byTaken: true), hasLength(3));
  });

  test('14.1 area, position, stars and kind', () async {
    index.rows = [
      for (final (i, name) in 'abcd'.split('').indexed) mediaRow(i + 1, 'Pictures/$name.jpg'),
      mediaRow(9, 'Pictures/v.mp4', isVideo: true, mimeType: 'video/mp4'),
    ];
    files['a.jpg'] = const PhotoMetadata(latitude: 41, longitude: 2, rating: 5);
    files['b.jpg'] = const PhotoMetadata(latitude: -17, longitude: 179, rating: 2);
    files['c.jpg'] = const PhotoMetadata(latitude: -18, longitude: -179);
    await updater.update();
    expect(await found(const PhotoFilter(area: PhotoArea(south: 0))), 'a');
    expect(await found(const PhotoFilter(area: PhotoArea(west: 170, east: -170))), 'b c');
    expect(await found(const PhotoFilter(area: PhotoArea(west: -180, east: 10))), 'a c');
    expect(await found(const PhotoFilter(isWithoutPosition: true)), 'd v');
    expect(await found(const PhotoFilter(minRating: 2)), 'a b');
    expect(await found(const PhotoFilter(kind: PhotoKind.video)), 'v');
    expect(await found(const PhotoFilter(kind: PhotoKind.image, isWithoutPosition: true)), 'd');
  });

  group('14.2 saved albums', () {
    const pictures = PhotoFolder(volume: 'primary', path: 'Pictures', count: 0);
    const filter = PhotoFilter(words: 'dog');

    setUp(() async {
      await Directory(p.join(folder.path, 'Pictures')).create();
      // The system finds the files that are there.
      index.onScan = () => index.albumFiles = {
        for (final file in Directory(p.join(folder.path, 'Pictures')).listSync())
          if (file.path.endsWith('.spalbum')) 'Pictures/${p.basename(file.path)}': 100,
      };
      index.rows = [mediaRow(1, 'Pictures/dog.jpg'), mediaRow(2, 'Pictures/cat.jpg')];
      await updater.update();
    });

    test('ALB-1, ALB-3 are kept in a file, and their content is always current', () async {
      final id = await photos.saveAlbum(pictures, 'Dogs', filter, SortOrder.initial);
      expect(id.path, 'Pictures/Dogs.spalbum');
      expect(await photos.hasSavedAlbum(pictures, 'Dogs'), isTrue);
      expect(await photos.hasSavedAlbum(pictures, 'Cats'), isFalse);
      final (album, content) = (await photos.savedAlbums()).single;
      expect((album.id, album.filter, album.order, content.images), (id, filter, SortOrder.initial, 1));
      index.rows = [...index.rows, mediaRow(3, 'Pictures/dog 2.jpg')];
      await updater.update();
      expect((await photos.savedAlbums()).single.$2.images, 2);
    });

    test('COL-12 can be renamed and deleted without touching photos', () async {
      final id = await photos.saveAlbum(pictures, 'Dogs', filter, SortOrder.initial);
      await photos.saveAlbum(pictures, 'Cats', filter, SortOrder.initial);
      await expectLater(photos.renameSavedAlbum(id, 'Cats'), throwsA(isA<FolderException>()));
      await expectLater(photos.renameSavedAlbum(id, 'a/b'), throwsA(isA<FolderException>()));
      final renamed = await photos.renameSavedAlbum(id, 'Hounds');
      expect([for (final (album, _) in await photos.savedAlbums()) album.id.name], ['Cats', 'Hounds']);
      await photos.deleteSavedAlbum(renamed);
      expect((await photos.savedAlbums()).single.$1.id.name, 'Cats');
      expect(await photos.countOf(const PhotoFilter()), 2);
    });

    test('ALB-5 a damaged or vanished file is left out without an error', () async {
      index.albumFiles = {'Pictures/gone.spalbum': 1, 'Pictures/bad.spalbum': 1};
      await File(p.join(folder.path, 'Pictures', 'bad.spalbum')).writeAsString('{"version":9}');
      expect(await photos.savedAlbums(), isEmpty);
    });
  });

  test('NFR-3 a search among 50 000 photos is quick', () async {
    await db.writeTransaction(
      (tx) => tx.executeBatch(
        'INSERT INTO photo (media_id, volume, path, folder, kind, modified, seen, marks) VALUES (?, ?, ?, ?, 0, 1, 1, 0)',
        [
          for (var i = 0; i < 50000; i++)
            [i, 'primary', 'Pictures/Trip ${i % 300}/IMG_$i holiday.jpg', 'Pictures/Trip ${i % 300}'],
        ],
      ),
    );
    // As a number of a photo: x777, xx777, 777x and 777xx, below 50000.
    final matching = [
      for (var i = 0; i < 50000; i++)
        if ('$i'.contains('777')) i,
    ].length;
    await expectWithin(const Duration(seconds: 1), () async {
      expect(await photos.countOf(const PhotoFilter(words: 'trip HOLIDAY 777')), matching);
    });
    await expectWithin(const Duration(seconds: 3), () async {
      expect((await photos.searchWords()).first.count, 50000);
    });
  });
}
