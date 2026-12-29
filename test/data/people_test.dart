import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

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

const _faces = (labels: false, faces: true);

/// A made-up face of the person with the number [person]. Those of a person have the similarity [closeness].
FoundFace _face(int person, {required int own, double closeness = 0.6, double left = 0.1}) => FoundFace(
  part: (left: left, top: 0.1, right: left + 0.2, bottom: 0.4),
  aspectRatio: 4 / 3,
  quality: 0.5,
  vector: Float32List(faceVectorLength)
    ..[person] = math.sqrt(closeness)
    ..[20 + own] = math.sqrt(1 - closeness),
);

void main() {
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
    photos = LibraryRepository(
      db: db,
      index: index,
      updater: updater,
      recycleBin: const OwnRecycleBin(),
      readCameraData: (_) async => const CameraData(),
    );
  });

  tearDown(() async {
    await photos.dispose();
    await updater.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  /// Photos with the numbers from [first] to [last].
  Future<void> have(int first, int last, {String folder = 'Pictures'}) async {
    index.rows = [...index.rows, for (var i = first; i <= last; i++) mediaRow(i, '$folder/$i.jpg', modified: 1000 + i)];
    await updater.update();
  }

  /// The scan finds the persons that [who] names in each photo, `null` for photos that are not looked at.
  Future<void> scan(List<int>? Function(int photo) who, {double closeness = 0.6}) async {
    for (final job in await photos.photosToLabel(1000, _faces)) {
      final id = job.id.value;
      if (who(id) case final persons?) {
        await photos.people.save(job, [
          for (final (i, person) in persons.indexed)
            _face(person, own: (id + 40 * i) % 100, closeness: closeness, left: 0.1 + 0.3 * i),
        ]);
      }
    }
    await photos.people.group();
  }

  Future<List<int>> waiting() async => [for (final job in await photos.photosToLabel(1000, _faces)) job.id.value];

  /// Persons with a name first, then the most photos.
  Future<List<PersonContent>> albums() async => personsWithAlbum(await photos.people.contents())
    ..sort((a, b) {
      if ((a.name == null) != (b.name == null)) return a.name == null ? 1 : -1;
      return b.count.compareTo(a.count);
    });

  Future<Map<String?, int>> counts() async => {
    for (final person in await photos.people.contents()) person.name ?? '${person.person}': person.count,
  };

  Future<List<int>> photosOf(int person) async {
    final list = await photos.photos(AlbumPhotos(PersonAlbumId(person)), SortOrder.initial);
    return [for (var i = 0; i < list.length; i++) list[i].id.value]..sort();
  }

  /// Two persons: the first in photos 1 to 6, the second in 4 to 10. Returns their numbers.
  Future<(int, int)> twoPersons() async {
    await have(1, 11);
    await scan((photo) => [if (photo <= 6) 0, if (photo >= 4 && photo <= 10) 1]);
    final [second, first] = await albums();
    return (first.person, second.person);
  }

  test('PEO-3 images are scanned, newest first, videos are not', () async {
    index.rows = [
      mediaRow(1, 'Pictures/a.jpg', modified: 10),
      mediaRow(2, 'Pictures/b.jpg', modified: 30),
      mediaRow(3, 'Pictures/v.mp4', modified: 40, isVideo: true, mimeType: 'video/mp4'),
    ];
    await updater.update();
    expect(await waiting(), [2, 1]);
    // What is missing decides what a photo is looked at for.
    final both = await photos.photosToLabel(1, (labels: true, faces: true));
    await photos.saveLabels(both.single, const []);
    final jobs = await photos.photosToLabel(9, (labels: true, faces: true));
    expect(
      {for (final job in jobs) job.id.value: job.wanted},
      {2: (labels: false, faces: true), 1: (labels: true, faces: true)},
    );
    await scan((_) => []);
    expect(await waiting(), isEmpty);
    expect((await photos.labelProgress(_faces)).waiting, 0);
    expect((await photos.labelProgress((labels: true, faces: true))).waiting, 1);
  });

  test('PEO-5 a photo with several faces is in the album of each person, once', () async {
    final (first, second) = await twoPersons();
    expect(await photosOf(first), [1, 2, 3, 4, 5, 6]);
    expect(await photosOf(second), [4, 5, 6, 7, 8, 9, 10]);
    expect([for (final person in await albums()) person.count], [7, 6]);
  });

  test('PEO-4 new photos join the persons who are known, who keep their numbers', () async {
    final (first, second) = await twoPersons();
    await photos.people.setName(first, 'Ann');
    await have(20, 30);
    await scan((_) => [0]);
    expect(await counts(), {'Ann': 17, '$second': 7});
    expect(await photosOf(first), hasLength(17));
  });

  test('PEO-6 the picture shows the best face, also of a photo with two', () async {
    await have(1, 5);
    await scan((_) => [0]);
    await db.execute('UPDATE face SET quality = 0.9 WHERE photo_id = 3');
    final face = (await albums()).single.face;
    expect(face.photo.id, const PhotoId(3));
    expect(face.part.right - face.part.left, closeTo((face.part.bottom - face.part.top) * 3 / 4, 1e-9));
  });

  group('PEO-24 the chosen face', () {
    Future<int> shown(int person) async =>
        (await photos.people.contents()).singleWhere((content) => content.person == person).face.photo.id.value;

    /// Photo 3 has the best face.
    Future<int> ann() async {
      await have(1, 6);
      await scan((_) => [0]);
      await db.execute('UPDATE face SET quality = 0.9 WHERE photo_id = 3');
      return (await albums()).single.person;
    }

    test('is on the tile until the user takes another one or none', () async {
      final person = await ann();
      final people = photos.people;
      final before = await people.facesOf(person);
      expect((before.faces.length, before.faces.first.photo.id.value, before.chosen), (6, 3, null));
      await people.setMainFace(person, const PhotoId(5));
      expect(await shown(person), 5);
      final after = await people.facesOf(person);
      expect((after.faces.first.photo.id.value, after.chosen?.photo.id.value), (3, 5));
      await people.setMainFace(person, const PhotoId(6));
      expect(await shown(person), 6);
      await people.setMainFace(person, null);
      expect(await shown(person), 3);
    });

    test('is not replaced by a better one of a new photo or by another scan', () async {
      final person = await ann();
      await photos.people.setMainFace(person, const PhotoId(5));
      await have(20, 22);
      await scan((_) => [0]);
      await db.execute('UPDATE face SET quality = 1 WHERE photo_id = 20');
      await photos.people.scanAgain();
      await scan((_) => [0]);
      expect(await shown(person), 5);
    });

    test('comes back with its photo', () async {
      final person = await ann();
      final people = photos.people;
      await people.setMainFace(person, const PhotoId(5));
      await people.remove(person, const [PhotoId(5)]);
      expect(await shown(person), 3);
      expect((await people.facesOf(person)).chosen, isNull);
      await people.putBack(person, const [PhotoId(5)]);
      expect(await shown(person), 5);
      final rows = index.rows;
      index.rows = [...rows]..removeAt(4);
      await updater.update();
      expect(await shown(person), 3);
      index.rows = rows;
      await updater.update();
      expect(await shown(person), 5);
    });

    test('must be one of this person', () async {
      final (first, _) = await twoPersons();
      await photos.people.setMainFace(first, const PhotoId(2));
      await expectLater(photos.people.setMainFace(first, const PhotoId(9)), throwsFormatException);
      expect(await shown(first), 2);
    });

    test('of a photo with two people is that of this person', () async {
      final (first, second) = await twoPersons();
      await photos.people.setMainFace(second, const PhotoId(4));
      final face = (await photos.people.facesOf(second)).chosen;
      final other = (await photos.people.facesOf(first)).faces.singleWhere((face) => face.photo.id.value == 4);
      expect(face?.part, isNot(other.part));
    });

    test('of the album whose name stays is kept when albums are merged', () async {
      final (first, second) = await twoPersons();
      final people = photos.people;
      await people.setMainFace(first, const PhotoId(1));
      await people.setMainFace(second, const PhotoId(10));
      await people.setName(second, 'Ann');
      await people.merge([first, second]);
      expect(await counts(), {'Ann': 10});
      expect(await shown(first), 10);
    });

    test('of either album is kept if the other has none', () async {
      final (first, second) = await twoPersons();
      await photos.people.setMainFace(second, const PhotoId(10));
      await photos.people.setName(first, 'Ann');
      await photos.people.merge([first, second]);
      expect(await shown(first), 10);
    });

    test('is in the questions too, and comes back after "Wrongly grouped"', () async {
      final (first, second) = await twoPersons();
      final people = photos.people;
      await people.setMainFace(first, const PhotoId(6));
      await people.setName(first, 'Ann');
      expect((await people.sameName(second, 'Ann'))?.faces.first.photo.id.value, 6);
      final undo = await people.scatter([first]);
      await undo();
      expect(await shown(first), 6);
    });
  });

  test('PEO-9 a name is trimmed, and a blank one takes it away', () async {
    final (first, _) = await twoPersons();
    await photos.people.setName(first, '  Ann ');
    expect((await albums()).first.name, 'Ann');
    await photos.people.setName(first, ' ');
    expect((await albums()).last.name, isNull);
  });

  test('PEO-10 the same name twice asks, Yes joins both, No keeps two', () async {
    final (first, second) = await twoPersons();
    final people = photos.people;
    await people.setName(first, 'Ann');
    expect(await people.sameName(second, 'Bob'), isNull);
    expect(await people.sameName(first, 'ann'), isNull);
    final question = await people.sameName(second, ' ANN ');
    expect((question?.person, question?.other), (first, second));
    expect((question?.faces.length, question?.otherFaces.length), (3, 3));
    await people.setName(second, 'Ann');
    expect([for (final person in await albums()) person.name], ['Ann', 'Ann']);
    if (question != null) await people.merge([question.person, question.other]);
    expect(await counts(), {'Ann': 10});
    expect(await photosOf(first), hasLength(10));
  });

  test('PEO-20 several persons become one, who keeps the name of the first, also for photos that come later', () async {
    await have(1, 18);
    await scan((photo) => [photo ~/ 6.1]);
    final [first, second, third] = [for (final person in await albums()) person.person];
    final people = photos.people;
    await people.setName(second, 'Ann');
    await people.setName(third, 'Bob');
    await people.merge([second, first, third]);
    expect(await counts(), {'Ann': 18});
    expect(await photosOf(second), hasLength(18));
    await have(20, 22);
    // One for each of the three, who do not look alike.
    await scan((photo) => [photo % 3]);
    expect(await counts(), {'Ann': 21});
    await expectLater(people.merge([first, second]), throwsFormatException);
    expect(await counts(), {'Ann': 21});
  });

  test('PEO-22 what was wrongly grouped never comes together again, and Undo brings it back', () async {
    final (first, second) = await twoPersons();
    final people = photos.people;
    await people.setName(first, 'Ann');
    await people.remove(first, const [PhotoId(1)]);
    final before = await db.getAll('SELECT id, person, part, scattered FROM face ORDER BY id');
    final undo = await people.scatter([first, second]);
    expect(await counts(), isEmpty);
    await people.scanAgain();
    await scan((photo) => [if (photo <= 6) 0, if (photo >= 4 && photo <= 10) 1]);
    expect(await counts(), isEmpty);
    await undo();
    expect(await counts(), {'Ann': 5, '$second': 7});
    expect(await db.getAll('SELECT id, person, part, scattered FROM face ORDER BY id'), before);
    // PEO-11: photo 1 still does not belong to her.
    expect(await db.getAll('SELECT person FROM not_person'), [
      {'person': first},
    ]);
  });

  test('PEO-23 a hidden album stays hidden and takes new photos, and all photos stay visible', () async {
    final (first, second) = await twoPersons();
    final people = photos.people;
    await people.setHidden([first], isHidden: true);
    expect([for (final person in await albums()) person.person], [second]);
    expect((await photos.photos(const FilteredPhotos(PhotoFilter()), SortOrder.initial)).length, 11);
    await have(20, 25);
    await scan((_) => [0]);
    expect([for (final person in await albums()) person.person], [second]);
    final hidden = (await people.contents()).singleWhere((person) => person.isHidden);
    expect((hidden.person, hidden.count), (first, 12));
    await people.setHidden([first], isHidden: false);
    expect(await albums(), hasLength(2));
  });

  test('PEO-22 a face that was wrongly grouped joins a person it clearly resembles', () async {
    await have(1, 5);
    await scan((_) => [0]);
    await photos.people.scatter([(await albums()).single.person]);
    await have(11, 15);
    await scan((_) => [0]);
    expect((await albums()).single.count, 10);
  });

  test('PEO-18 after an update with another rule the app looks again who has an album', () async {
    await twoPersons();
    await db.execute('UPDATE person SET clear = 2');
    await db.execute('UPDATE face SET vector = zeroblob(512) WHERE person = (SELECT min(id) FROM person)');
    await photos.people.group();
    expect((await db.getAll('SELECT clear FROM person ORDER BY id')).map((row) => row['clear']), [0, 1]);
    expect(await albums(), hasLength(1));
  });

  /// A person in photos 1 to 6 and a similar group, not joined, in 11 to [last]. Returns their numbers.
  Future<(int, int)> twoSimilar({int last = 16}) async {
    await have(1, 6);
    await scan((_) => [0]);
    final person = (await albums()).single.person;
    // Half of the faces of this group match hers with 0.5, the others not at all. Each other they match better.
    await have(11, last);
    for (final (i, job) in (await photos.photosToLabel(10, _faces)).indexed) {
      final vector = Float32List(faceVectorLength)
        ..[0] = i.isEven ? 0.5 / math.sqrt(0.6) : 0
        ..[1] = 0.72;
      final rest = 1 - similarityOf(vector, vector);
      vector[20 + job.id.value] = math.sqrt(rest);
      await photos.people.save(job, [
        FoundFace(part: (left: 0.1, top: 0.1, right: 0.3, bottom: 0.4), aspectRatio: 1, quality: 1, vector: vector),
      ]);
    }
    await photos.people.group();
    final group = await db.get('SELECT person FROM face ORDER BY photo_id DESC LIMIT 1');
    return (person, group['person'] as int);
  }

  Future<(int, String?)?> resembling(int person) async => switch (await photos.people.resembling(person)) {
    null => null,
    final question => (question.other, question.otherName),
  };

  test('PEO-23 nobody is asked about a hidden person, but the same name joins both into a visible album', () async {
    final (person, group) = await twoSimilar();
    final people = photos.people;
    await people.setName(group, 'Ann');
    await people.setHidden([group], isHidden: true);
    expect(await resembling(person), isNull);
    final question = await people.sameName(person, 'Ann');
    if (question == null) fail('No question');
    await people.merge([question.person, question.other]);
    expect((await albums()).single.count, 12);
  });

  test('PEO-19 any album asks, with a name or without, but never about two names', () async {
    final (person, group) = await twoSimilar();
    final people = photos.people;
    expect(await resembling(person), (group, null));
    expect(await resembling(group), (person, null));
    await people.setName(person, 'Ann');
    expect(await resembling(person), (group, null));
    expect(await resembling(group), (person, 'Ann'));
    await people.setName(group, 'Bob');
    expect(await resembling(person), isNull);
    expect(await resembling(group), isNull);
  });

  test('PEO-19 only albums with at least 5 photos are asked about', () async {
    final (person, group) = await twoSimilar(last: 14);
    expect(await resembling(person), isNull);
    // It has an album now, but still too few photos.
    await photos.people.setName(group, 'Ann');
    expect(await resembling(person), isNull);
    expect(await resembling(group), isNull);
  });

  test('PEO-19, PEO-18 a group that is no album as its faces differ is not asked about', () async {
    final (person, group) = await twoSimilar();
    await db.execute('UPDATE person SET clear = 0 WHERE id = ?', [group]);
    expect(await resembling(person), isNull);
  });

  test('PEO-8 the size of an album counts each photo once', () async {
    await twoPersons();
    await db.execute('UPDATE photo SET size = 100 * id');
    await db.execute(
      'INSERT INTO face (photo_id, x1, y1, x2, y2, aspect, quality, vector, version, person, placed) '
      'SELECT photo_id, x1, y1, x2, y2, aspect, quality, vector, version, person, placed FROM face WHERE photo_id = 1',
    );
    final sizes = [for (final person in await albums()) (person.count, person.bytes)];
    expect(sizes, [(7, 4900), (6, 2100)]);
  });

  test('PEO-19 No counts for both albums', () async {
    final (person, group) = await twoSimilar();
    final question = await photos.people.resembling(group);
    if (question == null) fail('No question');
    await photos.people.keepApart(question);
    expect(await resembling(group), isNull);
    expect(await resembling(person), isNull);
  });

  test('PEO-19, PEO-11 nobody is asked about after a face was taken out of the album of the other', () async {
    final (person, group) = await twoSimilar();
    await db.execute('INSERT INTO not_person (face_id, person) SELECT id, ? FROM face WHERE person = ? LIMIT 1', [
      person,
      group,
    ]);
    expect(await resembling(person), isNull);
    expect(await resembling(group), isNull);
  });

  test('PEO-19 Yes in an album without a name keeps that album, and the name of the other', () async {
    final (person, group) = await twoSimilar();
    await photos.people.setName(person, 'Ann');
    await photos.people.merge([group, person]);
    expect(await counts(), {'Ann': 12});
    expect(await photosOf(group), hasLength(12));
  });

  test('PEO-19 a similar group is asked about, never joined, and No is remembered', () async {
    final (person, _) = await twoSimilar();
    await photos.people.setName(person, 'Ann');
    expect(await photosOf(person), hasLength(6));
    final question = await photos.people.resembling(person);
    expect(question?.person, person);
    if (question == null) return;
    await photos.people.keepApart(question);
    expect(await photos.people.resembling(person), isNull);
    expect(await photosOf(person), hasLength(6));
    await db.execute('DELETE FROM different_person');
    await photos.people.merge([question.person, question.other]);
    expect(await photosOf(person), hasLength(12));
    expect(await photos.people.resembling(person), isNull);
  });

  test('PEO-11 a photo taken out stays out after another scan, and Undo brings it back', () async {
    final (first, second) = await twoPersons();
    final people = photos.people;
    await people.remove(first, const [PhotoId(4), PhotoId(1)]);
    expect(await photosOf(first), [2, 3, 5, 6]);
    // The other person in photo 4 is still there.
    expect(await photosOf(second), contains(4));
    await people.scanAgain();
    await scan((photo) => [if (photo <= 6) 0, if (photo >= 4 && photo <= 10) 1]);
    expect(await photosOf(first), [2, 3, 5, 6]);
    await people.putBack(first, const [PhotoId(4), PhotoId(1)]);
    expect(await photosOf(first), [1, 2, 3, 4, 5, 6]);
    await photos.people.group();
    expect((await counts()).values, unorderedEquals([6, 7]));
  });

  test('PEO-12 the search and the filter find the names, and the words offer them', () async {
    final (first, _) = await twoPersons();
    Future<int> count(PhotoFilter filter) => photos.countOf(filter);
    expect(await count(const PhotoFilter(words: 'ann')), 0);
    await photos.people.setName(first, 'Ann Lee');
    expect(await count(const PhotoFilter(words: 'ann')), 6);
    expect(await count(const PhotoFilter(words: 'lee 3')), 1);
    expect(await count(const PhotoFilter(place: 'ann lee')), 6);
    final words = {for (final word in await photos.searchWords()) word.text: word.count};
    expect(words['Ann Lee'], 6);
    photos.people.isShown = false;
    expect(await count(const PhotoFilter(words: 'ann')), 0);
    expect({for (final word in await photos.searchWords()) word.text}, isNot(contains('Ann Lee')));
  });

  test('PEO-13 photos of hidden albums are neither scanned nor counted', () async {
    await have(1, 5);
    await have(6, 7, folder: 'Pictures/Secret');
    await scan((_) => [0]);
    expect((await albums()).single.count, 7);
    const secret = FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Secret', count: 0));
    photos.options = const LibraryOptions().withHidden(secret, isHidden: true);
    expect((await albums()).single.count, 5);
    expect(await photosOf((await albums()).single.person), [1, 2, 3, 4, 5]);
    await have(8, 8, folder: 'Pictures/Secret');
    expect(await waiting(), isEmpty);
  });

  test('PEO-14 names survive a rebuild and other models', () async {
    final (first, second) = await twoPersons();
    await photos.people.setName(first, 'Ann');
    await photos.rebuild();
    expect(await counts(), {'Ann': 6, '$second': 7});
    // The vectors of another model cannot be compared. The places of the faces tell who is who.
    await db.execute('UPDATE face SET version = 0');
    await photos.people.scanAgain();
    expect(await counts(), {'Ann': 6, '$second': 7});
    await scan((photo) => [if (photo <= 6) 0, if (photo >= 4 && photo <= 10) 1]);
    expect(await counts(), {'Ann': 6, '$second': 7});
  });

  test('PEO-14, AUT-17 a photo that is gone for 30 days is forgotten, a name is not', () async {
    final (first, _) = await twoPersons();
    await photos.people.setName(first, 'Ann');
    final all = index.rows;
    index.rows = [all.last];
    await updater.update();
    expect(await photos.people.contents(), isEmpty);
    now = now.add(const Duration(days: 29));
    await updater.update();
    index.rows = all;
    await updater.update();
    expect((await counts())['Ann'], 6);
    index.rows = [all.last];
    await updater.update();
    now = now.add(const Duration(days: 31));
    await updater.update();
    expect((await db.get('SELECT count(*) AS n FROM face'))['n'], 0);
    expect((await db.getAll('SELECT name FROM person')).map((row) => row['name']), ['Ann']);
    index.rows = all;
    await updater.update();
    expect(await waiting(), hasLength(10));
  });

  test('PEO-14 a file that changed is scanned again, and an old result does not count', () async {
    await twoPersons();
    index.rows = [for (final row in index.rows) row.mediaId == 1 ? mediaRow(1, 'Pictures/1.jpg', modified: 9) : row];
    final old = LabelJob(id: const PhotoId(1), uri: '', modified: 1001, size: 10, wanted: _faces);
    await updater.update();
    expect(await waiting(), [1]);
    await photos.people.save(old, const []);
    expect(await waiting(), [1]);
    // The person is not in it any more.
    await scan((_) => []);
    expect([for (final person in await albums()) person.count], [7, 5]);
  });

  test('PEO-15 switched off, nothing is shown but the data stays; deleting forgets all', () async {
    final (first, _) = await twoPersons();
    await photos.people.setName(first, 'Ann');
    photos.people.isShown = false;
    expect(await photos.people.contents(), isEmpty);
    expect(await photos.people.hasData(), isTrue);
    photos.people.isShown = true;
    expect(await counts(), hasLength(2));
    await photos.people.deleteAll();
    expect(await photos.people.contents(), isEmpty);
    expect(await photos.people.hasData(), isFalse);
    expect(await waiting(), hasLength(11));
    for (final table in ['face', 'person', 'not_person', 'different_person']) {
      expect(await db.getAll('SELECT * FROM $table'), isEmpty);
    }
  });

  test('PEO-18 an album without a name needs faces that match closely, one with a name does not', () async {
    await have(1, 8);
    await scan((_) => [0], closeness: 0.4);
    expect(await albums(), isEmpty);
    final person = (await photos.people.contents()).single;
    expect((person.count, person.isClear), (8, false));
    await photos.people.setName(person.person, 'Ann');
    expect((await albums()).single.name, 'Ann');
  });

  test('AUT-15 a photo that cannot be read is skipped after 3 attempts, and only for faces', () async {
    await have(1, 1);
    final job = (await photos.photosToLabel(1, _faces)).single;
    for (var i = 0; i < labelAttempts; i++) {
      expect(await waiting(), [1]);
      await photos.people.countFailure(job);
    }
    expect(await waiting(), isEmpty);
    expect(await photos.photosToLabel(1, (labels: true, faces: true)), hasLength(1));
  });

  test('PEO-2 names and faces are no tags and no labels', () async {
    final (first, _) = await twoPersons();
    await photos.people.setName(first, 'Ann');
    final details = await photos.details(const PhotoId(1));
    expect(details?.tags, isEmpty);
    expect(details?.labels, isEmpty);
    expect(await photos.tagCounts(), isEmpty);
  });
}
