import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

import 'timing.dart';

/// A made-up face of [person], from 0 to 19. Two different faces of a person have the similarity [closeness], those of
/// different persons 0. [own], from 0 to 107, tells the faces of a person apart.
Float32List _vector(int person, int own, {double closeness = 0.6}) => Float32List(faceVectorLength)
  ..[person] = math.sqrt(closeness)
  ..[20 + own] = math.sqrt(1 - closeness);

/// A face between the persons [a] and [b]: its similarity to a face of each is [toA] and [toB].
Float32List _between(int a, double toA, int b, double toB, {required int own}) {
  final (x, y) = (toA / math.sqrt(0.6), toB / math.sqrt(0.6));
  return Float32List(faceVectorLength)
    ..[a] = x
    ..[b] = y
    ..[20 + own] = math.sqrt(1 - x * x - y * y);
}

LibraryFace _face(
  int id,
  Float32List vector, {
  int? photo,
  int? person,
  int? part,
  bool isPlaced = false,
  bool isPoor = false,
}) => LibraryFace(
  id: id,
  photo: photo ?? id,
  person: person,
  part: part,
  vector: vector,
  isPlaced: isPlaced || person != null,
  isPoor: isPoor,
);

const _none = FaceDecisions();

/// One find of the model: a face from the front, unless [nose] says that it is turned.
List<double> _find(double score, double left, double top, double width, {double? height, double? nose}) => [
  score,
  left,
  top,
  width,
  height ?? width,
  ...[left + width * 0.3, top + width * 0.4],
  ...[left + width * 0.7, top + width * 0.4],
  ...[left + width * (nose ?? 0.5), top + width * 0.6],
  ...[left + width * 0.35, top + width * 0.8],
  ...[left + width * 0.65, top + width * 0.8],
];

List<FaceFind> _choose(List<List<double>> finds, {int width = 1000, int height = 800}) =>
    chooseFaces(Float32List.fromList([for (final find in finds) ...find]), width: width, height: height);

PersonContent _person(int person, {String? name, int count = 9, bool isClear = true}) => PersonContent(
  person: person,
  name: name,
  count: count,
  bytes: 0,
  newest: 0,
  isClear: isClear,
  face: const FacePicture(
    photo: PhotoEntry(id: PhotoId(1), kind: PhotoKind.image, modified: 0, duration: null),
    part: (left: 0, top: 0, right: 1, bottom: 1),
  ),
);

void main() {
  group('the finds of the model', () {
    test('PEO-5 doubtful, repeated and small faces are left out, the surest comes first', () {
      final faces = _choose([
        _find(0.85, 100, 100, 100),
        _find(0.95, 105, 102, 100),
        _find(0.79, 500, 100, 100),
        _find(0.9, 700, 100, 19),
        _find(0.99, 500, 500, 20),
      ]);
      expect([for (final face in faces) face.left], [500, 105]);
    });

    test('PEO-5 a photo may show no face at all', () {
      expect(_choose([]), isEmpty);
      expect(() => chooseFaces(Float32List(16), width: 10, height: 10), throwsArgumentError);
    });

    test('PEO-6 a large, sure face from the front suits a tile best', () {
      final [front, turned, small] = _choose([
        _find(0.95, 0, 0, 200),
        _find(0.94, 300, 0, 200, nose: 0.65),
        _find(0.93, 600, 0, 50),
      ]);
      expect(front.quality, closeTo(0.95, 0.001));
      expect(turned.quality, lessThan(front.quality));
      expect(small.quality, closeTo(0.93 / 4, 0.001));
    });

    test('PEO-6 the place of a face stays within the photo', () {
      final part = _choose([_find(0.9, -50, 700, 200)]).single.partOf(1000, 800);
      expect((part.left, part.top, part.bottom), (0, 0.875, 1));
      expect(part.right, closeTo(0.15, 1e-6));
    });

    test('PEO-16 a face is turned, scaled and moved to where the model expects it', () {
      const wanted = [
        38.2946, 51.6963, 73.5318, 51.5014, 56.0252, 71.7366, 41.5493, 92.3655, 70.7299, 92.2041, //
      ];
      // Three times as large, upside down and somewhere else.
      final points = [for (final (i, value) in wanted.indexed) (i.isEven ? 900 : 700) - 3 * value];
      final face = FaceFind(score: 1, left: 0, top: 0, width: 1, height: 1, points: points);
      final [a, b, c, d, e, f] = face.alignment;
      for (var i = 0; i < 10; i += 2) {
        expect(a * points[i] + b * points[i + 1] + c, closeTo(wanted[i], 1e-6));
        expect(d * points[i] + e * points[i + 1] + f, closeTo(wanted[i + 1], 1e-6));
      }
      final lost = FaceFind(score: 1, left: 0, top: 0, width: 1, height: 1, points: List.filled(10, 5));
      expect(() => lost.alignment, throwsStateError);
    });

    test('PEO-6 the tile shows a square with some room around the face, within the photo', () {
      const face = (left: 0.4, top: 0.4, right: 0.5, bottom: 0.6);
      final square = squareAround(face, aspectRatio: 2);
      expect((square.right - square.left) * 2, closeTo(square.bottom - square.top, 1e-9));
      expect(square.bottom - square.top, closeTo(0.34, 1e-9));
      expect((square.left + square.right) / 2, closeTo(0.45, 1e-9));
      final corner = squareAround((left: 0, top: 0.8, right: 0.1, bottom: 1), aspectRatio: 2);
      expect([corner.left, corner.bottom], [0, closeTo(1, 1e-9)]);
      expect(corner.bottom - corner.top, closeTo(0.34, 1e-9));
      final all = squareAround((left: 0, top: 0.1, right: 1, bottom: 0.9), aspectRatio: 0.5);
      expect((all.left, all.right), (0, 1));
      expect(all.bottom - all.top, closeTo(0.5, 1e-9));
      expect(() => squareAround(face, aspectRatio: 0), throwsArgumentError);
    });
  });

  group('groups', () {
    test('PEO-4 faces of the same person come together, others do not', () {
      final result = groupFaces([
        for (var i = 0; i < 12; i++) _face(i, _vector(i % 3, i)),
        _face(50, _vector(7, 50)),
      ], _none);
      expect(result.assigned, hasLength(12));
      expect({for (var i = 0; i < 12; i++) (i % 3, result.assigned[i])}, hasLength(3));
      expect(result.assigned.values.toSet(), hasLength(3));
      expect(result.assigned.values.every((person) => person < 0), isTrue);
      expect(result.joined, isEmpty);
    });

    test('PEO-4 a new photo joins the person who is known, who keeps the number', () {
      final result = groupFaces([
        for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7),
        _face(3, _vector(0, 3)),
      ], _none);
      expect(result.assigned, {3: 7});
      expect(result.clear, {7: true});
    });

    test('PEO-4 two persons that turn out to be one are joined into the larger', () {
      final result = groupFaces([
        for (var i = 0; i < 2; i++) _face(i, _vector(0, i), person: 7),
        for (var i = 2; i < 5; i++) _face(i, _vector(0, i), person: 8),
        _face(5, _vector(0, 5)),
      ], _none);
      expect(result.joined, {7: 8});
      expect(result.assigned[5], 8);
    });

    test('PEO-4 nothing changes without new faces', () {
      final result = groupFaces([
        _face(0, _vector(0, 0), person: 7),
        _face(1, _vector(0, 1), person: 8),
        _face(2, _vector(0, 2), isPlaced: true),
      ], _none);
      expect([result.assigned, result.joined, result.clear], everyElement(isEmpty));
    });

    test('PEO-5 a face that is not clearly like somebody is assigned to nobody', () {
      final result = groupFaces([
        for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7),
        _face(3, _between(0, 0.25, 1, 0, own: 3)),
      ], _none);
      expect(result.assigned, isEmpty);
    });

    test('PEO-5 the more similar person gets the face', () {
      final result = groupFaces([
        for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7),
        for (var i = 3; i < 6; i++) _face(i, _vector(1, i), person: 8),
        _face(6, _between(0, 0.35, 1, 0.5, own: 6)),
      ], _none);
      expect(result.assigned, {6: 8});
    });

    test('PEO-17 two faces in the same photo are not the same person', () {
      Float32List less(int own) => _vector(0, own, closeness: 0.5);
      final result = groupFaces([_face(0, less(0), photo: 1), _face(1, less(1), photo: 1)], _none);
      expect(result.assigned, isEmpty);
      // Not even by way of a third one: only one of the two joins it.
      final third = groupFaces([
        _face(0, less(0), photo: 1),
        _face(1, less(1), photo: 1),
        _face(2, less(2), photo: 2),
      ], _none);
      expect(third.assigned, hasLength(2));
    });

    test('PEO-17 one photo with a mirror or a collage does not keep a person apart', () {
      Float32List alike(int own) => _vector(0, own, closeness: 0.65);
      final result = groupFaces([
        for (var i = 0; i < 4; i++) _face(i, alike(i), person: 7),
        for (var i = 4; i < 7; i++) _face(i, alike(i), person: 8, photo: i == 4 ? 0 : i),
        _face(9, alike(9)),
      ], _none);
      expect(result.joined, {8: 7});
    });

    test('PEO-17 a few photos with both do not keep a person apart, many do', () {
      Float32List less(int own) => _vector(0, own, closeness: 0.5);
      // So many of the ten faces of the second group are in a photo with the first.
      FaceGrouping share(int count, {FaceDecisions decisions = _none}) => groupFaces([
        for (var i = 0; i < 20; i++) _face(i, less(i), person: 7),
        for (var i = 20; i < 30; i++) _face(i, less(i), person: 8, photo: i < 20 + count ? i - 20 : i),
        _face(40, less(40)),
      ], decisions);
      expect(share(1).joined, {8: 7});
      expect(share(2).joined, isEmpty);
      expect(
        share(1, decisions: const FaceDecisions(named: {7})).joined,
        isEmpty,
        reason: 'PEO-19',
      );
    });

    test('PEO-19 does not ask if only a few faces match', () {
      final known = [for (var i = 0; i < 6; i++) _face(i, _vector(0, i), person: 7)];
      // All of the first two match, none of the others.
      List<LibraryFace> group(int others) => [
        for (var i = 10; i < 12; i++) _face(i, _vector(0, i), person: 8),
        for (var i = 12; i < 12 + others; i++) _face(i, _vector(1, i), person: 8),
      ];
      expect(mostSimilarPerson(known, {8: group(2)}), 8);
      expect(mostSimilarPerson(known, {8: group(4)}), isNull);
    });

    test('PEO-18 an album has to be more alike than a mix', () {
      List<Float32List> mix(double closeness) => [
        for (var i = 0; i < 3; i++) _vector(0, i),
        for (var i = 3; i < 30; i++) _vector(0, i, closeness: closeness),
      ];
      expect([hasClearFaces(mix(0.45)), hasClearFaces(mix(0.38))], [true, false]);
    });

    test('PEO-19 asks although a few photos show both', () {
      Float32List less(int own) => _vector(0, own, closeness: 0.5);
      final known = [for (var i = 0; i < 20; i++) _face(i, less(i), person: 7)];
      List<LibraryFace> other(int together) => [
        for (var i = 20; i < 30; i++) _face(i, less(i), person: 8, photo: i < 20 + together ? i - 20 : i),
      ];
      expect(mostSimilarPerson(known, {8: other(1)}), 8);
      expect(mostSimilarPerson(known, {8: other(2)}), isNull);
    });

    test('PEO-21 poor faces start no group and bring nobody together', () {
      final result = groupFaces([for (var i = 0; i < 6; i++) _face(i, _vector(0, i), isPoor: true)], _none);
      expect(result.assigned, isEmpty);
      // Two good ones are too few to join.
      final few = groupFaces([
        for (var i = 0; i < 2; i++) _face(i, _vector(0, i), person: 7),
        _face(2, _vector(0, 2), isPoor: true),
      ], _none);
      expect(few.assigned, isEmpty);
    });

    test('PEO-21 a poor face joins a person it clearly resembles, also one that is new or grew', () {
      final known = [for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7)];
      LibraryFace poor(double similarity, {bool isPlaced = false, int photo = 9}) =>
          _face(9, _between(0, similarity, 1, 0, own: 9), isPoor: true, isPlaced: isPlaced, photo: photo);
      expect(groupFaces([...known, poor(0.45)], _none).assigned, {9: 7});
      expect(groupFaces([...known, poor(0.35)], _none).assigned, isEmpty);
      expect(groupFaces([...known, poor(0.45, photo: 1)], _none).assigned, isEmpty, reason: 'PEO-17');
      expect(groupFaces([...known, poor(0.45, isPlaced: true)], _none).assigned, isEmpty);
      expect(groupFaces([...known, poor(0.45, isPlaced: true), _face(3, _vector(0, 3))], _none).assigned, {3: 7, 9: 7});
      const isNot = FaceDecisions(
        notPerson: {
          9: {7},
        },
      );
      expect(groupFaces([...known, poor(0.45)], isNot).assigned, isEmpty, reason: 'PEO-11');
      final fresh = groupFaces([for (var i = 0; i < 3; i++) _face(i, _vector(0, i)), poor(0.45)], _none);
      expect(fresh.assigned.values.toSet(), hasLength(1));
      expect(fresh.assigned, hasLength(4));
    });

    test('PEO-21 poor faces do not change whom a person resembles', () {
      final result = groupFaces([
        for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7),
        for (var i = 3; i < 12; i++) _face(i, _vector(1, i), person: 7, isPoor: true),
        _face(20, _vector(0, 20)),
        _face(21, _vector(1, 21)),
      ], _none);
      expect(result.assigned, {20: 7});
      expect([isPoorFace(0.1), isPoorFace(0.3)], [true, false]);
    });

    test('PEO-20 a new face joins a merged person if it resembles one part, and becomes part of it', () {
      final merged = [
        for (var i = 0; i < 12; i++) _face(i, _vector(i ~/ 4, i), person: 7, part: i < 4 ? null : i ~/ 4),
      ];
      final result = groupFaces([...merged, _face(20, _vector(2, 20)), _face(21, _vector(0, 21))], _none);
      expect(result.assigned, {20: 7, 21: 7});
      expect(result.parts, {20: 2});
      // PEO-17 and PEO-11 hold for the whole person.
      final photo = groupFaces([...merged, _face(20, _vector(2, 20), photo: 0)], _none);
      expect(photo.assigned, isEmpty);
      const isNot = FaceDecisions(
        notPerson: {
          20: {7},
        },
      );
      expect(groupFaces([...merged, _face(20, _vector(2, 20))], isNot).assigned, isEmpty);
    });

    test('PEO-20 the parts of a person who goes into another one stay apart', () {
      final result = groupFaces([
        for (var i = 0; i < 6; i++) _face(i, _vector(0, i), person: 7),
        for (var i = 6; i < 10; i++) _face(i, _vector(i < 8 ? 1 : 0, i), person: 8, part: i < 8 ? null : 3),
        _face(20, _vector(0, 20)),
      ], _none);
      expect(result.joined, {8: 7});
      expect(result.parts, {6: 8, 7: 8});
    });

    test('PEO-19 a single face joins a person with a name, a group does not', () {
      final known = [for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7)];
      const named = FaceDecisions(named: {7});
      expect(groupFaces([...known, _face(3, _vector(0, 3))], named).assigned, {3: 7});
      final group = [
        for (var i = 3; i < 6; i++) _face(i, _vector(0, i), person: 8),
        _face(6, _between(0, 0.5, 1, 0, own: 6), photo: 99),
      ];
      final result = groupFaces([...known, ...group], named);
      expect(result.joined, isEmpty);
    });

    test('PEO-4 many new photos of a person with a name join it at once, though they are more alike', () {
      final result = groupFaces([
        for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7),
        // Taken at the same party.
        for (var i = 3; i < 9; i++) _face(i, _vector(0, i % 2 + 3, closeness: 0.5)),
      ], const FaceDecisions(named: {7}));
      expect(result.assigned, {for (var i = 3; i < 9; i++) i: 7});
      expect(result.joined, isEmpty);
    });

    test('PEO-10 two persons with a name are never joined', () {
      final result = groupFaces([
        _face(0, _vector(0, 0), person: 7),
        _face(1, _vector(0, 1), person: 8),
        _face(2, _vector(0, 2)),
      ], const FaceDecisions(named: {7, 8}));
      expect(result.joined, isEmpty);
      expect(result.assigned.keys, [2]);
    });

    test('PEO-11 a face never comes back to the person it is not', () {
      final result = groupFaces(
        [
          for (var i = 0; i < 3; i++) _face(i, _vector(0, i), person: 7),
          _face(3, _vector(0, 3, closeness: 0.5)),
          _face(4, _vector(0, 4)),
        ],
        const FaceDecisions(
          notPerson: {
            3: {7},
          },
        ),
      );
      expect(result.assigned, {4: 7});
    });

    test('PEO-19 persons who are not the same stay apart, also after one of them was joined with a third', () {
      final result = groupFaces(
        [
          for (var i = 0; i < 2; i++) _face(i, _vector(0, i), person: 7),
          for (var i = 2; i < 4; i++) _face(i, _vector(0, i), person: 8),
          for (var i = 4; i < 7; i++) _face(i, _vector(0, i), person: 9),
          _face(7, _vector(0, 7)),
        ],
        const FaceDecisions(
          different: {
            7: {8},
            8: {7},
          },
        ),
      );
      final persons = {7, 8, 9}.difference(result.joined.keys.toSet());
      expect(persons, hasLength(2));
      expect(persons.intersection({7, 8}), isNotEmpty);
    });

    test('PEO-18 three faces have to match another one closely, and all have to be alike enough', () {
      expect(hasClearFaces([_vector(0, 0), _vector(0, 1)]), isFalse);
      final mixed = [for (var i = 0; i < 8; i++) _vector(i ~/ 4, i)];
      expect(hasClearFaces(mixed), isFalse);
      // The user who merged both knows better (PEO-20).
      expect(isClearPerson([mixed.sublist(0, 4), mixed.sublist(4)]), isTrue);
      expect(isClearPerson(const []), isFalse);
      expect(hasClearFaces([for (var i = 0; i < 3; i++) _vector(0, i)]), isTrue);
      expect(hasClearFaces([for (var i = 0; i < 9; i++) _vector(0, i, closeness: 0.45)]), isFalse);
    });

    test('PEO-19 asks about whoever resembles a person, unless both are in one photo', () {
      final known = [for (var i = 0; i < 6; i++) _face(i, _vector(0, i), person: 7)];
      List<LibraryFace> group(int person, int from, double closeness, {int? photo}) => [
        for (var i = from; i < from + 3; i++)
          _face(
            i,
            _between(0, closeness, 1, 0, own: i),
            person: person,
            photo: photo ?? i,
          ),
      ];
      expect(mostSimilarPerson(known, {8: group(8, 10, 0.4)}), isNull);
      expect(mostSimilarPerson(known, {8: group(8, 10, 0.44), 9: group(9, 20, 0.5)}), 9);
      expect(mostSimilarPerson(known, {8: group(8, 10, 0.44), 9: group(9, 20, 0.5, photo: 0)}), 8);
      expect(mostSimilarPerson(known, {}), isNull);
    });

    test('PEO-14 a new scan finds the faces again, by their place or by their look', () {
      const left = (left: 0.1, top: 0.1, right: 0.3, bottom: 0.4);
      const right = (left: 0.6, top: 0.1, right: 0.8, bottom: 0.4);
      FoundFace found(PhotoPart part, Float32List vector) =>
          FoundFace(part: part, aspectRatio: 1, quality: 1, vector: vector);
      final before = [(part: left, vector: _vector(0, 0)), (part: right, vector: _vector(1, 1))];
      expect(matchFaces(before, [found(right, _vector(1, 1)), found(left, _vector(0, 0))]), [1, 0]);
      // The photo was turned over by an editor: both changed places.
      expect(matchFaces(before, [found(left, _vector(1, 1)), found(right, _vector(0, 0))]), [1, 0]);
      // Somebody else is there now.
      expect(matchFaces(before, [found(left, _vector(5, 5))]), [null]);
      // Another model: vectors cannot be compared.
      expect(matchFaces([(part: left, vector: null)], [found(right, _vector(5, 5)), found(left, _vector(5, 6))]), [
        null,
        0,
      ]);
      // One old face is not found twice.
      expect(matchFaces([before.first], [found(left, _vector(0, 0)), found(left, _vector(0, 1))]), [0, null]);
    });

    test('NFR-3 new photos are put to 10 000 known faces in less than a second', () {
      final random = math.Random(1);
      Float32List near(int person) {
        final vector = Float32List.fromList([for (var i = 0; i < faceVectorLength; i++) random.nextDouble() - 0.5]);
        final middle = math.Random(person);
        for (var i = 0; i < faceVectorLength; i++) {
          vector[i] += 1.2 * (middle.nextDouble() - 0.5);
        }
        final length = math.sqrt(similarityOf(vector, vector));
        for (var i = 0; i < faceVectorLength; i++) {
          vector[i] /= length;
        }
        return vector;
      }

      final faces = [
        for (var i = 0; i < 10000; i++)
          i < 7000 ? _face(i, near(i % 300), person: 1 + i % 300) : _face(i, near(1000 + i), isPlaced: true),
        for (var i = 10000; i < 10050; i++) _face(i, near(i % 300)),
      ];
      expect(groupFaces(faces, _none).assigned.keys.where((id) => id >= 10000), hasLength(50));
      expectWithin(const Duration(seconds: 1), () => groupFaces(faces, _none));
    });
  });

  group('albums', () {
    test('PEO-7, PEO-18 strangers and unclear faces have no album, a name always brings one', () {
      final persons = personsWithAlbum([
        _person(1, count: 4),
        _person(2, count: 5),
        _person(3, isClear: false),
        _person(4, name: 'Ann', count: 1, isClear: false),
        _person(5, name: 'Bob', count: 0),
      ]);
      expect([for (final person in persons) person.person], [2, 4]);
    });
  });
}
