import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/src/faces/face_geometry.dart';
import 'package:photo_core/src/view_geometry.dart';

/// Raised when the models or their settings change. All photos are then looked at again (`PEO-14`).
const int facesVersion = 1;

/// Numbers in the vector of a face.
const int faceVectorLength = 128;

/// Groups are joined while the average similarity of their faces is at least this (`docs/face-grouping.md`).
const double _samePerson = 0.3;

/// Two faces with at least this similarity match closely (`PEO-18`).
const double _closeMatch = 0.5;

/// So many faces of an album without a name have to match another one in it closely (`PEO-18`).
const int _closeFaces = 3;

/// The faces of an album without a name have at least this average similarity (`PEO-18`).
const double _leastAlike = 0.42;

/// Two faces in the same photo with at least this similarity may be one person, as in a mirror (`PEO-17`).
const double _samePersonInPhoto = 0.6;

/// Two groups may be one person although some photos show both, as a face may be in the wrong group. So many of the faces
/// of the smaller group at most (`PEO-17`).
const double _mostTogether = 0.1;

/// A face with a lower [FaceFind.quality] is a poor one (`PEO-21`).
const double _poorQuality = 0.2;

/// A poor face joins a person from this average similarity on, if they have enough good faces (`PEO-21`).
const double _poorJoins = 0.4;
const int _goodFaces = 3;

/// The average of the best few similarities from which on the user is asked (`PEO-19`).
const double _resemblance = 0.42;
const int _bestPairs = 5;

/// A few pairs may match by chance, so the average of all has to be at least this, too (`PEO-19`).
const double _leastResemblance = 0.24;

/// A scanned photo that was cut or edited may hold the same face elsewhere. Then the vectors decide.
const double _sameFace = 0.6;
const double _samePlace = 0.5;

/// A face the models found in a photo.
class FoundFace {
  /// Creates it.
  const FoundFace({required this.part, required this.aspectRatio, required this.quality, required this.vector});

  /// Its place in the upright photo.
  final PhotoPart part;

  /// Width of the upright photo divided by its height.
  final double aspectRatio;

  /// How well it suits a tile ([FaceFind.quality]).
  final double quality;

  /// Compared with those of other faces. It has the length 1 and [faceVectorLength] numbers.
  final Float32List vector;
}

/// A face in the library.
class LibraryFace {
  /// Creates it.
  const LibraryFace({
    required this.id,
    required this.photo,
    required this.person,
    required this.vector,
    required this.isPlaced,
    this.part,
    this.isPoor = false,
  });

  /// Its number.
  final int id;

  /// The number of its photo.
  final int photo;

  /// Whom it belongs to, `null` if nobody is known.
  final int? person;

  /// See [FoundFace.vector].
  final Float32List vector;

  /// Whether it was compared with the others already.
  final bool isPlaced;

  /// To which part of [person] it belongs. The user may have merged groups that do not look alike, such as a child at
  /// different ages. They stay parts of the person, so that a new face only has to resemble one of them (`PEO-20`).
  final int? part;

  /// Whether it only joins others, and never brings them together: a poor one ([isPoorFace]), or one that the user
  /// said was wrongly grouped (`PEO-21`, `PEO-22`).
  final bool isPoor;
}

/// Whether a face of [quality] tells too little to start a group (`PEO-21`).
bool isPoorFace(double quality) => quality < _poorQuality;

/// What [groupFaces] decided.
class FaceGrouping {
  /// Creates it.
  const FaceGrouping({required this.assigned, required this.parts, required this.joined, required this.clear});

  /// The faces that belong to a person now. A person below 0 is a new one.
  final Map<int, int> assigned;

  /// The parts of their persons ([LibraryFace.part]) that these faces belong to, without those of the first part.
  final Map<int, int> parts;

  /// Persons that were there before and went into another one.
  final Map<int, int> joined;

  /// For the persons with other faces than before: whether enough faces match closely (`PEO-18`).
  final Map<int, bool> clear;
}

/// What the user decided. The app never goes against it.
class FaceDecisions {
  /// Creates it.
  const FaceDecisions({this.named = const {}, this.notPerson = const {}, this.different = const {}});

  /// Persons with a name.
  final Set<int> named;

  /// For a face the persons it is not (`PEO-11`).
  final Map<int, Set<int>> notPerson;

  /// For a person others who are not the same (`PEO-19`). Each pair is there in both directions.
  final Map<int, Set<int>> different;
}

/// Puts the faces that are not placed yet to the persons they resemble, or together as new persons (`PEO-4`).
///
/// The two most similar groups of good faces are joined, again and again. Then poor faces go to the persons they
/// resemble (`PEO-21`). Groups that are together in more than a few photos stay apart (`PEO-17`), and a group that was
/// there before never joins a person with a name, as the user is asked instead (`PEO-19`).
FaceGrouping groupFaces(List<LibraryFace> faces, FaceDecisions decisions) {
  final groups = <_Group>[];
  final byPerson = <int, _Group>{};
  final poor = <LibraryFace>[];
  for (final face in faces) {
    final person = face.person;
    if (person == null && face.isPoor) {
      poor.add(face);
      continue;
    }
    final group = person == null
        ? (_Group(null, isNamed: false)..isNew = !face.isPlaced)
        : byPerson.putIfAbsent(person, () => _Group(person, isNamed: decisions.named.contains(person)));
    group.add(face, decisions);
    if (person == null) groups.add(group);
  }
  groups.addAll(byPerson.values);
  // Only a new or changed group can have a partner, as the others were compared before.
  final open = [
    for (final group in groups)
      if (group.isNew) group,
  ];
  void findBest(_Group group) {
    group
      ..best = null
      ..similarity = _samePerson;
    for (final other in groups) {
      if (identical(other, group)) continue;
      final similarity = group.similarityTo(other);
      if (similarity >= group.similarity && group.mayJoin(other, decisions)) {
        group
          ..best = other
          ..similarity = similarity;
      }
    }
  }

  open.forEach(findBest);
  final (assigned, joined) = (<int, int>{}, <int, int>{});
  final changed = <_Group>{};
  var next = -1;
  while (true) {
    _Group? first;
    for (final group in open) {
      if (group.best != null && (first == null || group.similarity > first.similarity)) first = group;
    }
    final second = first?.best;
    if (first == null || second == null) break;
    final (kept, gone) = first.isBefore(second) ? (first, second) : (second, first);
    if (gone.person case final person?) joined[person] = kept.person ?? (throw StateError('The older one is kept'));
    final isUnknown = kept.person == null;
    final person = kept.person ??= next--;
    for (final face in [...gone.faces, if (isUnknown) ...kept.faces]) {
      assigned[face.id] = person;
    }
    kept.take(gone);
    groups.remove(gone);
    open.remove(gone);
    changed
      ..remove(gone)
      ..add(kept);
    if (!open.contains(kept)) open.add(kept);
    findBest(kept);
    for (final group in open) {
      if (identical(group, kept)) continue;
      if (identical(group.best, gone) || identical(group.best, kept)) {
        findBest(group);
      } else {
        final similarity = group.similarityTo(kept);
        if (similarity > group.similarity && group.mayJoin(kept, decisions)) {
          group
            ..best = kept
            ..similarity = similarity;
        }
      }
    }
  }
  for (final face in poor) {
    _Group? group;
    _Part? part;
    var highest = _poorJoins;
    for (final other in groups) {
      // The others were compared before.
      if (other.person == null || face.isPlaced && !changed.contains(other)) continue;
      for (final candidate in other.parts) {
        if (candidate.good < _goodFaces) continue;
        final similarity = candidate.similarityToFace(face);
        if (similarity >= highest && other.mayTake(face, decisions)) {
          (group, part, highest) = (other, candidate, similarity);
        }
      }
    }
    if (group == null || part == null) continue;
    assigned[face.id] = group.person ?? (throw StateError('Has a person'));
    group.addTo(part, face, decisions);
    changed.add(group);
  }
  // A person may have gone into one that went into another.
  int last(int person) {
    var result = person;
    while (joined[result] != null) {
      result = joined[result] ?? result;
    }
    return result;
  }

  return FaceGrouping(
    assigned: assigned.map((face, person) => MapEntry(face, last(person))),
    parts: {
      for (final group in changed)
        for (final _Part(:key, :faces) in group.parts)
          if (key != null)
            for (final face in faces)
              if (assigned.containsKey(face.id)) face.id: key,
    },
    joined: {
      for (final person in joined.keys)
        if (person > 0) person: last(person),
    },
    clear: {
      for (final group in changed)
        ?group.person: isClearPerson([
          for (final part in group.parts) [for (final face in part.faces) face.vector],
        ]),
    },
  );
}

/// Whether the [parts] of a person are clearly those of one person (`PEO-18`). The user who merged several knows that
/// they are.
bool isClearPerson(Iterable<List<Float32List>> parts) => parts.length > 1 || parts.any(hasClearFaces);

/// Whether enough of [faces] match another one closely, and all are alike enough (`PEO-18`).
bool hasClearFaces(List<Float32List> faces) {
  if (faces.length < _closeFaces || _averageSimilarity(faces) < _leastAlike) return false;
  final close = <int>{};
  for (var i = 1; i < faces.length; i++) {
    for (var j = 0; j < i; j++) {
      if (similarityOf(faces[i], faces[j]) < _closeMatch) continue;
      close
        ..add(i)
        ..add(j);
      if (close.length >= _closeFaces) return true;
    }
  }
  return false;
}

/// The average similarity of all pairs.
double _averageSimilarity(List<Float32List> faces) {
  final sum = Float32List(faceVectorLength);
  var own = 0.0;
  for (final face in faces) {
    own += similarityOf(face, face);
    for (var i = 0; i < faceVectorLength; i++) {
      sum[i] += face[i];
    }
  }
  return (similarityOf(sum, sum) - own) / (faces.length * (faces.length - 1));
}

/// Whether [some] and [others] are two persons, as too many photos show both and they do not look alike (`PEO-17`). A
/// single face is another person as soon as one photo does.
bool _areTogether(Map<int, List<LibraryFace>> some, Map<int, List<LibraryFace>> others) {
  final (few, many) = some.length < others.length ? (some, others) : (others, some);
  int count(Map<int, List<LibraryFace>> photos) => photos.values.fold(0, (sum, faces) => sum + faces.length);
  int? most;
  var together = 0;
  for (final MapEntry(key: photo, value: faces) in few.entries) {
    for (final other in many[photo] ?? const <LibraryFace>[]) {
      together += faces.where((face) => similarityOf(face.vector, other.vector) < _samePersonInPhoto).length;
      if (together == 0) continue;
      most ??= (math.min(count(some), count(others)) * _mostTogether).floor();
      if (together > most) return true;
    }
  }
  return false;
}

Map<int, List<LibraryFace>> _byPhoto(List<LibraryFace> faces) {
  final result = <int, List<LibraryFace>>{};
  for (final face in faces) {
    result.putIfAbsent(face.photo, () => []).add(face);
  }
  return result;
}

/// The person who resembles the one with the faces [known] most, `null` if nobody does (`PEO-19`). [others] are the
/// faces of persons the user may be asked about.
int? mostSimilarPerson(List<LibraryFace> known, Map<int, List<LibraryFace>> others) {
  final photos = _byPhoto(known);
  int? found;
  var highest = _resemblance;
  for (final MapEntry(key: person, value: faces) in others.entries) {
    // They are together in a photo (PEO-17).
    if (_areTogether(_byPhoto(faces), photos)) continue;
    // The best few of all pairs, the lowest first.
    final best = List.filled(_bestPairs, -1.0);
    var sum = 0.0;
    for (final face in faces) {
      for (final other in known) {
        final similarity = similarityOf(face.vector, other.vector);
        sum += similarity;
        if (similarity <= best.first) continue;
        best
          ..first = similarity
          ..sort();
      }
    }
    if (sum < _leastResemblance * faces.length * known.length) continue;
    final average = best.reduce((a, b) => a + b) / _bestPairs;
    if (average >= highest) (found, highest) = (person, average);
  }
  return found;
}

/// Finds the faces of the last scan again in a new one of the same photo, so that they keep their person and what the
/// user decided (`PEO-11`, `PEO-14`). Returns the index of the old face for each new one, or `null`.
///
/// A [before] has no vector if another model made it. Then only the place counts.
List<int?> matchFaces(List<({PhotoPart part, Float32List? vector})> before, List<FoundFace> after) {
  final pairs = <(double, int, int)>[];
  for (final (i, face) in after.indexed) {
    for (final (j, old) in before.indexed) {
      final overlap = overlapOf(face.part, old.part);
      final vector = old.vector;
      final similarity = vector == null ? null : similarityOf(face.vector, vector);
      final isSame = overlap >= _samePlace && (similarity ?? 1) >= _samePerson || (similarity ?? 0) >= _sameFace;
      if (isSame) pairs.add((overlap + (similarity ?? 0), i, j));
    }
  }
  pairs.sort((a, b) => b.$1.compareTo(a.$1));
  final result = List<int?>.filled(after.length, null);
  final used = <int>{};
  for (final (_, i, j) in pairs) {
    if (result[i] == null && used.add(j)) result[i] = j;
  }
  return result;
}

/// How similar two faces are, from -1 to 1.
double similarityOf(Float32List a, Float32List b) {
  if (a.length != faceVectorLength || b.length != faceVectorLength) {
    throw ArgumentError('The vector of a face has $faceVectorLength numbers, not ${a.length} and ${b.length}');
  }
  var sum = 0.0;
  for (var i = 0; i < faceVectorLength; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

/// Faces that look alike. The average similarity of all pairs of two parts follows from the sums of their vectors. Poor
/// faces are not in the sum, as they would make everybody look alike (`PEO-21`).
class _Part {
  _Part(this.key);

  /// See [LibraryFace.part].
  final int? key;
  final faces = <LibraryFace>[];
  final _sum = Float32x4List(faceVectorLength ~/ 4);

  /// Number of faces in the sum.
  int good = 0;

  void add(LibraryFace face) {
    faces.add(face);
    if (face.isPoor) return;
    good++;
    final sum = Float32List.sublistView(_sum);
    for (var i = 0; i < faceVectorLength; i++) {
      sum[i] += face.vector[i];
    }
  }

  void take(_Part other) {
    faces.addAll(other.faces);
    good += other.good;
    for (var i = 0; i < _sum.length; i++) {
      _sum[i] += other._sum[i];
    }
  }

  /// The average similarity of the good faces to [face].
  double similarityToFace(LibraryFace face) => similarityOf(Float32List.sublistView(_sum), face.vector) / good;

  /// The average similarity of each good face here with each one there.
  double similarityTo(_Part other) {
    if (good == 0 || other.good == 0) return -1;
    var sum = Float32x4.zero();
    for (var i = 0; i < _sum.length; i++) {
      sum += _sum[i] * other._sum[i];
    }
    return (sum.x + sum.y + sum.z + sum.w) / (good * other.good);
  }
}

/// Faces of one person. Most have a single part.
class _Group {
  _Group(this.person, {required this.isNamed});

  int? person;
  final bool isNamed;
  bool isNew = false;
  final parts = <_Part>[];
  int count = 0;
  final photos = <int, List<LibraryFace>>{};

  /// Persons that one of the faces is not.
  final barred = <int>{};

  /// Persons who went into this one, and itself.
  late final persons = <int>{?person};

  Iterable<LibraryFace> get faces => parts.expand((part) => part.faces);

  _Group? best;
  double similarity = 0;

  void add(LibraryFace face, FaceDecisions decisions) {
    if (face.vector.length != faceVectorLength) {
      throw ArgumentError.value(face.vector.length, 'face', 'must have $faceVectorLength numbers');
    }
    final key = person == null ? null : face.part;
    var part = parts.where((part) => part.key == key).firstOrNull;
    if (part == null) parts.add(part = _Part(key));
    addTo(part, face, decisions);
  }

  void addTo(_Part part, LibraryFace face, FaceDecisions decisions) {
    part.add(face);
    count++;
    photos.putIfAbsent(face.photo, () => []).add(face);
    barred.addAll(decisions.notPerson[face.id] ?? const {});
  }

  void take(_Group other) {
    final (_, own, similar) = _closest(other);
    own.take(similar);
    for (final part in other.parts) {
      if (!identical(part, similar)) parts.add(_Part(part.key ?? other.person)..take(part));
    }
    count += other.count;
    for (final MapEntry(key: photo, value: faces) in other.photos.entries) {
      photos.putIfAbsent(photo, () => []).addAll(faces);
    }
    barred.addAll(other.barred);
    persons.addAll(other.persons);
  }

  /// Whether this one keeps its number when both are joined: with a name, then known, then larger, then older.
  bool isBefore(_Group other) {
    if (isNamed != other.isNamed) return isNamed;
    final (own, others) = (person, other.person);
    if (own == null || others == null) return own != null;
    if (own < 0 != others < 0) return own > 0;
    if (count != other.count) return count > other.count;
    return own.abs() < others.abs();
  }

  /// How similar the most similar parts of both are.
  double similarityTo(_Group other) => _closest(other).$1;

  (double, _Part, _Part) _closest(_Group other) {
    var result = (parts.first.similarityTo(other.parts.first), parts.first, other.parts.first);
    if (parts.length == 1 && other.parts.length == 1) return result;
    for (final part in parts) {
      for (final third in other.parts) {
        final similarity = part.similarityTo(third);
        if (similarity > result.$1) result = (similarity, part, third);
      }
    }
    return result;
  }

  /// Whether it is a group that the user may have seen. New photos come together first, and are none (`PEO-4`).
  bool get isKnownGroup => count > 1 && persons.any((person) => person > 0);

  bool mayJoin(_Group other, FaceDecisions decisions) {
    if (isNamed && other.isNamed) return false;
    if (isNamed && other.isKnownGroup || other.isNamed && isKnownGroup) return false;
    if (barred.any(other.persons.contains) || other.barred.any(persons.contains)) return false;
    for (final person in persons) {
      if (decisions.different[person]?.any(other.persons.contains) ?? false) return false;
    }
    return !_areTogether(photos, other.photos);
  }

  /// Whether a single [face] may become one of this person.
  bool mayTake(LibraryFace face, FaceDecisions decisions) =>
      !(decisions.notPerson[face.id]?.any(persons.contains) ?? false) &&
      !_areTogether({
        face.photo: [face],
      }, photos);
}
