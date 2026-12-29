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
  const onlyLabels = (labels: true, faces: false);
  late Directory folder;
  late SqliteDatabase db;
  late FakeIndex index;
  late LibraryUpdater updater;
  late LibraryRepository photos;
  var now = DateTime(2026, 5);

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('simplyphoto_test');
    db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
    index = FakeIndex();
    now = DateTime(2026, 5);
    updater = LibraryUpdater(
      db: db,
      index: index,
      access: FakeAccess(fullAccess),
      bin: const OwnRecycleBin(),
      readFiles: (paths) async => [for (final _ in paths) const MetadataFound(PhotoMetadata())],
      now: () => now,
    );
    photos =
        LibraryRepository(
            db: db,
            index: index,
            updater: updater,
            recycleBin: const OwnRecycleBin(),
            readCameraData: (_) async => const CameraData(),
          )
          ..labelTexts = const LabelTexts(
            own: {
              'dog': ['Hund', 'Tier'],
              'iceCream': ['Speiseeis', 'Essen'],
            },
            english: {
              'dog': ['Dog', 'Animal'],
              'iceCream': ['Ice cream', 'Food'],
            },
          );
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  Future<List<int>> waiting() async => [for (final job in await photos.photosToLabel(10, onlyLabels)) job.id.value];

  Future<void> label(Map<int, List<String>> labels) async {
    for (final job in await photos.photosToLabel(100, onlyLabels)) {
      if (labels[job.id.value] case final found?) await photos.saveLabels(job, found);
    }
  }

  Future<(int, int)> progress() async {
    final progress = await photos.labelProgress(onlyLabels);
    return (progress.done, progress.total);
  }

  void fill() => index.rows = [
    mediaRow(1, 'Pictures/a.jpg', modified: 10),
    mediaRow(2, 'Pictures/b.jpg', modified: 30),
    mediaRow(3, 'Pictures/v.mp4', modified: 40, isVideo: true, mimeType: 'video/mp4'),
    mediaRow(4, 'Pictures/c.jpg', modified: 20),
  ];

  test('AUT-2 no videos, AUT-8 the newest photos first, SET-2 all images are counted', () async {
    fill();
    await updater.update();
    expect(await waiting(), [2, 4, 1]);
    expect(await progress(), (0, 3));
    await label({
      2: ['dog'],
    });
    expect(await waiting(), [4, 1]);
    expect(await progress(), (1, 3));
  });

  test('AUT-15 a photo that failed comes last, and is skipped after 3 attempts', () async {
    fill();
    await updater.update();
    final job = (await photos.photosToLabel(1, onlyLabels)).single;
    await photos.countLabelFailure(job);
    expect(await waiting(), [4, 1, 2]);
    await photos.countLabelFailure(job);
    await photos.countLabelFailure(job);
    expect(await waiting(), [4, 1]);
    expect(await progress(), (1, 3));
  });

  test('14.1 the filter finds photos in which nothing was recognized, not those that wait, nor videos', () async {
    fill();
    await updater.update();
    Future<List<int>> found() async {
      final list = await photos.photos(const FilteredPhotos(PhotoFilter(isWithoutLabels: true)), SortOrder.initial);
      return [for (var i = 0; i < list.length; i++) list[i].id.value]..sort();
    }

    expect(await found(), isEmpty);
    await label({
      1: [],
      2: ['dog'],
    });
    expect(await found(), [1]);
    // The only one left cannot be read.
    for (var i = 0; i < labelAttempts; i++) {
      expect(await found(), [1]);
      await photos.countLabelFailure((await photos.photosToLabel(1, onlyLabels)).single);
    }
    expect(await found(), [1, 4]);
    // A new list of words: the old result counts until a photo was looked at again.
    await photos.forgetLabels();
    expect(await found(), [1]);
    await label({
      1: ['dog'],
      2: [],
    });
    expect(await found(), [2]);
  });

  test('AUT-16 a photo whose file changed is recognized again, and keeps its labels until then', () async {
    fill();
    await updater.update();
    final old = await photos.photosToLabel(3, onlyLabels);
    await label({
      1: [],
      2: ['dog'],
      4: [],
    });
    index.rows = [for (final row in index.rows) row.mediaId == 2 ? mediaRow(2, 'Pictures/b.jpg', modified: 50) : row];
    await updater.update();
    expect(await waiting(), [2]);
    expect((await photos.details(const PhotoId(2)))?.labels, ['Hund', 'Tier']);
    // What was seen in the old picture says nothing about the new one.
    await photos.saveLabels(old.first, ['iceCream']);
    expect(await waiting(), [2]);
  });

  test('AUT-16 labels stay when the index learns the date of a file only later', () async {
    index.rows = [mediaRow(1, 'Pictures/a.jpg', modified: null)];
    await updater.update();
    await label({
      1: ['dog'],
    });
    index.rows = [mediaRow(1, 'Pictures/a.jpg')];
    await updater.update();
    expect(await waiting(), isEmpty);
  });

  test('AUT-17 labels survive a rebuild and the absence of a photo, but only for 30 days', () async {
    fill();
    await updater.update();
    await label({
      1: ['dog'],
      2: ['dog'],
      4: ['dog'],
    });
    await photos.rebuild();
    expect(await waiting(), isEmpty);
    final all = index.rows;
    index.rows = [all.first];
    await updater.update();
    now = now.add(const Duration(days: 29));
    await updater.update();
    index.rows = all;
    await updater.update();
    expect(await waiting(), isEmpty);
    index.rows = [all.first];
    await updater.update();
    now = now.add(const Duration(days: 31));
    await updater.update();
    index.rows = all;
    await updater.update();
    expect(await waiting(), [2, 4]);
  });

  test('AUT-5 a search finds labels in both languages, with their general words', () async {
    fill();
    await updater.update();
    await label({
      1: ['dog'],
      2: ['iceCream', 'dog'],
      4: [],
    });
    Future<int> count(String words) => photos.countOf(PhotoFilter(words: words));
    expect(await count('hund'), 2);
    expect(await count('dog'), 2);
    expect(await count('ice cream'), 1);
    expect(await count('animal essen'), 1);
    // The key of a label is no word.
    expect(await count('icecream'), 0);
  });

  test('SEA-8 labels are words of the search in the language of the app', () async {
    fill();
    await updater.update();
    await label({
      1: ['dog'],
      2: ['iceCream', 'dog'],
      4: [],
    });
    final words = {for (final word in await photos.searchWords()) word.text: word.count};
    expect((words['Hund'], words['Tier'], words['Speiseeis'], words['Dog']), (2, 2, 1, null));
  });

  test('AUT-1 the details show the labels, but not as tags', () async {
    fill();
    await updater.update();
    await label({
      1: ['iceCream', 'dog'],
    });
    final details = await photos.details(const PhotoId(1));
    expect(details?.labels, ['Speiseeis', 'Essen', 'Hund', 'Tier']);
    expect(details?.tags, isEmpty);
    expect(await photos.tagCounts(), isEmpty);
  });
}
