import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/filter_condition.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// [PeopleLibrary] in the library's database.
///
/// The commands run one after another: grouping reads all faces, decides without holding up the database, and then
/// writes what it decided.
class PeopleStore implements PeopleLibrary {
  /// Creates the store. [shown] is the condition for photos the user wants to see. [onChanged] is called after a
  /// change, `isUrgent` if the user is waiting for it.
  PeopleStore(this._db, {required this._shown, required this._onChanged});

  final SqliteDatabase _db;
  final Future<Condition> Function() _shown;
  final void Function({required bool isUrgent}) _onChanged;
  Future<void> _last = Future.value();

  /// Most faces that are compared for a question. More make it slower but not better.
  static const _knownFaces = 200;
  static const _otherFaces = 20;

  /// Faces of each person that a question shows.
  static const _facesShown = 3;

  /// `photo.face_state` once the faces of a photo are known.
  static const _scanned = 9;

  static const _time = 'coalesce(taken, modified * 1000)';
  static const _pictureColumns = 'photo_id, kind, modified, duration, x1, y1, x2, y2, aspect';

  /// Whether the user chose the face for the tile of its person (PEO-24).
  static const _isMain = '(face.id IS (SELECT main_face FROM person WHERE person.id = face.person))';

  /// How well a face suits a tile. The one the user chose comes before all others, whose quality is at most 1.
  static const _rank = '$_isMain * 2 + quality';

  bool _isShown = true;

  @override
  bool get isShown => _isShown;

  @override
  set isShown(bool value) {
    if (value == _isShown) return;
    _isShown = value;
    _onChanged(isUrgent: true);
  }

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  Future<List<PersonContent>> contents() async {
    if (!_isShown) return const [];
    final (shown, parameters) = await _shown();
    final from = 'FROM face JOIN photo ON photo.id = photo_id WHERE person IS NOT NULL AND $shown GROUP BY person';
    final (persons, counts, faces) = await _db.readTransaction(
      (tx) async => (
        await tx.getAll('SELECT id, name, clear, hidden FROM person'),
        // Two faces in one photo are one photo.
        await tx.getAll(
          'SELECT person, count(*) AS count, max(time) AS newest, sum(size) AS bytes FROM '
          '(SELECT person, $_time AS time, coalesce(size, 0) AS size $from, photo_id) GROUP BY person',
          parameters,
        ),
        // SQLite takes the other columns from the row with the highest value.
        await tx.getAll('SELECT person, max($_rank), $_pictureColumns $from', parameters),
      ),
    );
    final known = {for (final row in persons) row['id'] as int: row};
    final pictures = {for (final row in faces) row['person'] as int: _pictureOf(row)};
    return [
      for (final row in counts)
        if ((known[row['person']], pictures[row['person']]) case (final person?, final face?))
          PersonContent(
            person: person['id'] as int,
            name: person['name'] as String?,
            count: row['count'] as int,
            bytes: row['bytes'] as int,
            newest: row['newest'] as int,
            isClear: person['clear'] != 0,
            face: face,
            isHidden: person['hidden'] == 1,
          ),
    ];
  }

  static FacePicture _pictureOf(Map<String, dynamic> row) {
    final duration = row['duration'] as int? ?? 0;
    return FacePicture(
      photo: PhotoEntry(
        id: PhotoId(row['photo_id'] as int),
        kind: PhotoKind.values[row['kind'] as int],
        modified: row['modified'] as int,
        duration: duration == 0 ? null : Duration(milliseconds: duration),
      ),
      part: squareAround(_partOf(row), aspectRatio: row['aspect'] as double),
    );
  }

  static PhotoPart _partOf(Map<String, dynamic> row) =>
      (left: row['x1'] as double, top: row['y1'] as double, right: row['x2'] as double, bottom: row['y2'] as double);

  static Float32List _vectorOf(Object? blob) => switch (blob) {
    // Copied, as the numbers may begin anywhere in the memory of the row.
    final Uint8List bytes => Float32List.sublistView(Uint8List.fromList(bytes)),
    _ => throw const FormatException('A face without a vector'),
  };

  @override
  Future<bool> hasData() async =>
      await _db.getOptional('SELECT 1 FROM face UNION ALL SELECT 1 FROM person LIMIT 1') != null;

  @override
  Future<void> deleteAll() => _inTurn(() async {
    await _db.writeTransaction((tx) async {
      for (final table in ['face', 'person', 'not_person', 'different_person']) {
        await tx.execute('DELETE FROM $table');
      }
      await tx.execute('UPDATE photo SET face_state = 0 WHERE face_state > 0');
    });
    _onChanged(isUrgent: true);
  });

  @override
  Future<void> save(LabelJob job, List<FoundFace> faces) => _inTurn(() async {
    final isChanged = await _db.writeTransaction((tx) async {
      final photo = job.id.value;
      final updated = await tx.execute(
        'UPDATE photo SET face_state = $_scanned WHERE id = ? AND modified = ? AND size IS ? RETURNING id',
        [photo, job.modified, job.size],
      );
      if (updated.isEmpty) return false;
      final before = await tx.getAll('SELECT * FROM face WHERE photo_id = ?', [photo]);
      final matches = matchFaces([
        for (final row in before)
          (part: _partOf(row), vector: row['version'] == facesVersion ? _vectorOf(row['vector']) : null),
      ], faces);
      for (final (i, face) in faces.indexed) {
        final (:left, :top, :right, :bottom) = face.part;
        final values = [
          left, top, right, bottom, face.aspectRatio, face.quality, //
          Uint8List.sublistView(face.vector), facesVersion,
        ];
        final match = matches[i];
        if (match == null) {
          await tx.execute(
            'INSERT INTO face (x1, y1, x2, y2, aspect, quality, vector, version, photo_id) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [...values, photo],
          );
        } else {
          // Whoever has a person keeps it. The others are compared again.
          await tx.execute(
            'UPDATE face SET x1 = ?, y1 = ?, x2 = ?, y2 = ?, aspect = ?, quality = ?, vector = ?, version = ?, '
            'placed = person IS NOT NULL WHERE id = ?',
            [...values, before[match]['id']],
          );
        }
      }
      final gone = [
        for (final (i, row) in before.indexed)
          if (!matches.contains(i)) row['id'] as int,
      ];
      await _deleteFaces(tx, 'id IN (SELECT value FROM json_each(?))', [jsonEncode(gone)]);
      return faces.isNotEmpty || gone.isNotEmpty;
    });
    if (isChanged) _onChanged(isUrgent: false);
  });

  static Future<void> _deleteFaces(SqliteWriteContext tx, String where, List<Object?> parameters) async {
    await tx.execute('DELETE FROM not_person WHERE face_id IN (SELECT id FROM face WHERE $where)', parameters);
    await tx.execute('DELETE FROM face WHERE $where', parameters);
  }

  @override
  Future<void> countFailure(LabelJob job) => _db.execute(
    'UPDATE photo SET face_state = face_state + 1 WHERE id = ? AND face_state < $labelAttempts',
    [job.id.value],
  );

  @override
  Future<void> scanAgain() => _db.execute('UPDATE photo SET face_state = 0 WHERE face_state > 0');

  @override
  Future<void> group() => _inTurn(_group);

  Future<void> _group() async {
    final unknown = await _db.getAll('SELECT id FROM person WHERE clear = 2');
    for (final row in unknown) {
      await _findClear(row['id'] as int);
    }
    if (unknown.isNotEmpty) _onChanged(isUrgent: false);
    const hasNew = 'SELECT 1 FROM face WHERE placed = 0 AND version = $facesVersion LIMIT 1';
    if (await _db.getOptional(hasNew) == null) return;
    final (placed, grouping) = await _db.readLock((tx) => tx.computeWithDatabase(_decide));
    final FaceGrouping(:assigned, :parts, :joined, :clear) = grouping;
    await _db.writeTransaction((tx) async {
      for (final MapEntry(key: from, value: into) in joined.entries) {
        await _joinPersons(tx, from: from, into: into);
      }
      final numbers = <int, int>{};
      for (final person in {...assigned.values, ...clear.keys}) {
        if (person >= 0) continue;
        final added = await tx.execute('INSERT INTO person (name) VALUES (NULL) RETURNING id');
        numbers[person] = added.first['id'] as int;
      }
      int number(int person) => numbers[person] ?? person;
      await tx.executeBatch('UPDATE face SET person = ?, part = ? WHERE id = ?', [
        for (final MapEntry(key: face, value: person) in assigned.entries) [number(person), parts[face], face],
      ]);
      await tx.executeBatch('UPDATE person SET clear = ? WHERE id = ?', [
        for (final MapEntry(key: person, value: isClear) in clear.entries) [isClear ? 1 : 0, number(person)],
      ]);
      await tx.execute('UPDATE face SET placed = 1 WHERE id IN (SELECT value FROM json_each(?))', [jsonEncode(placed)]);
    });
    if (assigned.isNotEmpty) _onChanged(isUrgent: false);
  }

  /// Compares the faces, on the isolate of the database. Returns those that were new, and what follows.
  static Future<(List<int>, FaceGrouping)> _decide(CommonDatabase db) async {
    Map<int, Set<int>> sets(String sql) {
      final result = <int, Set<int>>{};
      for (final [key, value] in db.select(sql).rows) {
        result.putIfAbsent(key! as int, () => {}).add(value! as int);
      }
      return result;
    }

    final faces = [
      for (final [id, photo, person, vector, placed, part, quality, scattered]
          in db
              .select(
                'SELECT id, photo_id, person, vector, placed, part, quality, scattered FROM face WHERE version = $facesVersion',
              )
              .rows)
        LibraryFace(
          id: id! as int,
          photo: photo! as int,
          person: person as int?,
          vector: _vectorOf(vector),
          isPlaced: placed == 1,
          part: part as int?,
          isPoor: scattered == 1 || isPoorFace(quality! as double),
        ),
    ];
    final decisions = FaceDecisions(
      // Whoever the user hid is as decided as somebody with a name.
      named: {
        for (final [id] in db.select('SELECT id FROM person WHERE name IS NOT NULL OR hidden = 1').rows) id! as int,
      },
      notPerson: sets('SELECT face_id, person FROM not_person'),
      different: sets('SELECT one, other FROM different_person UNION ALL SELECT other, one FROM different_person'),
    );
    return (
      [
        for (final face in faces)
          if (!face.isPlaced) face.id,
      ],
      groupFaces(faces, decisions),
    );
  }

  /// What was decided about [from] holds for [into] from now on. Its faces stay a part of their own (PEO-20).
  static Future<void> _joinPersons(SqliteWriteContext tx, {required int from, required int into}) async {
    // The picture goes with the name that stays (PEO-24).
    await tx.execute(
      'UPDATE person SET name = coalesce(person.name, other.name), main_face = '
      'CASE WHEN person.name IS NULL AND other.name IS NOT NULL THEN coalesce(other.main_face, person.main_face) '
      'ELSE coalesce(person.main_face, other.main_face) END '
      'FROM (SELECT name, main_face FROM person WHERE id = ?2) AS other WHERE id = ?1',
      [into, from],
    );
    await tx.execute('UPDATE face SET person = ?1, part = coalesce(part, ?2) WHERE person = ?2', [into, from]);
    await tx.execute('UPDATE OR IGNORE not_person SET person = ? WHERE person = ?', [into, from]);
    await tx.execute('DELETE FROM not_person WHERE person = ?', [from]);
    // Whoever belongs to this person now was put there on purpose.
    await tx.execute(
      'DELETE FROM not_person WHERE person = ?1 AND face_id IN (SELECT id FROM face WHERE person = ?1)',
      [into],
    );
    await tx.execute(
      'INSERT OR IGNORE INTO different_person (one, other) '
      'SELECT min(?1, third), max(?1, third) FROM '
      '(SELECT CASE WHEN one = ?2 THEN other ELSE one END AS third FROM different_person WHERE ?2 IN (one, other)) '
      'WHERE third != ?1',
      [into, from],
    );
    await tx.execute('DELETE FROM different_person WHERE ?1 IN (one, other)', [from]);
    await tx.execute('DELETE FROM person WHERE id = ?', [from]);
  }

  @override
  Future<void> setName(int person, String? name) => _inTurn(() async {
    final text = name?.trim() ?? '';
    await _db.execute('UPDATE person SET name = ? WHERE id = ?', [if (text.isEmpty) null else text, person]);
    _onChanged(isUrgent: true);
  });

  /// The names, for [namesOfPersons] and the conditions of a filter.
  Future<List<(int, String)>> _names() async => [
    if (_isShown)
      for (final row in await _db.getAll('SELECT id, name FROM person WHERE name IS NOT NULL ORDER BY id'))
        (row['id'] as int, row['name'] as String),
  ];

  /// The photos of everybody called [name], `null` if nobody is (PEO-12).
  Future<Condition?> photosOfName(String name) async {
    final wanted = foldText(name.trim());
    final persons = [
      for (final (person, name) in await _names())
        if (foldText(name) == wanted) person,
    ];
    if (persons.isEmpty) return null;
    return (
      'id IN (SELECT photo_id FROM face WHERE person IN (SELECT value FROM json_each(?)))',
      <Object?>[jsonEncode(persons)],
    );
  }

  /// SQL for the names of the persons in a photo, with [separator] between, or for nothing (PEO-12).
  Future<String> namesOfPersons(String separator) async => (await _names()).isEmpty
      ? 'NULL'
      : '(SELECT group_concat(name, $separator) FROM person WHERE name IS NOT NULL AND id IN '
            '(SELECT person FROM face WHERE photo_id = photo.id))';

  @override
  Future<PersonQuestion?> sameName(int person, String name) async {
    final wanted = foldText(name.trim());
    for (final (other, name) in await _names()) {
      if (other == person || foldText(name) != wanted) continue;
      final (faces, otherFaces) = await (_picturesOf(other), _picturesOf(person)).wait;
      // Whoever has no photos now can take these without a question.
      if (otherFaces.isEmpty) continue;
      return PersonQuestion(person: other, other: person, faces: faces, otherFaces: otherFaces);
    }
    return null;
  }

  Future<List<FacePicture>> _picturesOf(int person) async {
    final (shown, parameters) = await _shown();
    return [
      for (final row in await _db.getAll(
        'SELECT max($_rank) AS best, $_pictureColumns FROM face JOIN photo ON photo.id = photo_id '
        'WHERE person = ? AND $shown GROUP BY photo_id ORDER BY best DESC LIMIT $_facesShown',
        [person, ...parameters],
      ))
        _pictureOf(row),
    ];
  }

  @override
  Future<PersonQuestion?> resembling(int person) async {
    if (!_isShown) return null;
    final (shown, parameters) = await _shown();
    final other = await _db.readLock((tx) => tx.computeWithDatabase(_findResembling(person, shown, parameters)));
    if (other == null) return null;
    final (faces, otherFaces, names) = await (_picturesOf(person), _picturesOf(other), _names()).wait;
    if (faces.isEmpty || otherFaces.isEmpty) return null;
    return PersonQuestion(
      person: person,
      other: other,
      faces: faces,
      otherFaces: otherFaces,
      otherName: {for (final (id, name) in names) id: name}[other],
    );
  }

  static Future<int?> Function(CommonDatabase) _findResembling(int person, String shown, List<Object?> parameters) =>
      (db) async {
        List<LibraryFace> read(String where, List<Object?> values, int most) => [
          for (final [id, photo, person, vector, _]
              in db
                  .select(
                    '''
            SELECT * FROM (
              SELECT face.id, photo_id, person, vector, row_number() OVER (PARTITION BY person ORDER BY quality DESC)
                AS place
              FROM face JOIN photo ON photo.id = photo_id
              WHERE version = $facesVersion AND $shown AND $where
            ) WHERE place <= $most''',
                    [...parameters, ...values],
                  )
                  .rows)
            LibraryFace(
              id: id! as int,
              photo: photo! as int,
              person: person as int?,
              vector: _vectorOf(vector),
              isPlaced: true,
            ),
        ];

        bool isTooSmall(List<LibraryFace> faces) => {for (final face in faces) face.photo}.length < smallestPersonAlbum;
        final known = read('person = ?', [person], _knownFaces);
        if (isTooSmall(known)) return null;
        final others = <int, List<LibraryFace>>{};
        for (final face in read(
          // Whoever has no album is not asked about (PEO-18, PEO-23), and two names were given to two people (PEO-10).
          'person IN (SELECT id FROM person WHERE id != $person AND hidden = 0 AND (name IS NOT NULL OR clear != 0) '
          'AND (name IS NULL OR (SELECT name FROM person WHERE id = $person) IS NULL)) '
          'AND person NOT IN (SELECT one + other - $person FROM different_person WHERE $person IN (one, other)) '
          // The user took a face of one of them out of the album of the other already (PEO-11).
          'AND person NOT IN (SELECT face.person FROM face JOIN not_person ON face_id = face.id '
          'WHERE not_person.person = $person AND face.person IS NOT NULL) '
          'AND person NOT IN (SELECT not_person.person FROM face JOIN not_person ON face_id = face.id '
          'WHERE face.person = $person)',
          const [],
          _otherFaces,
        )) {
          others.putIfAbsent(face.person ?? (throw StateError('Has a person')), () => []).add(face);
        }
        others.removeWhere((_, faces) => isTooSmall(faces));
        return mostSimilarPerson(known, others);
      };

  @override
  Future<void> merge(List<int> persons) => _inTurn(() async {
    final [into, ...others] = persons;
    await _db.writeTransaction((tx) async {
      if (await tx.getOptional('SELECT 1 FROM person WHERE id = ?', [into]) == null) {
        throw const FormatException('This person is not known any more');
      }
      for (final from in others) {
        await _joinPersons(tx, from: from, into: into);
      }
      // One of them may have been hidden, but not the album the user makes now.
      await tx.execute('UPDATE person SET hidden = 0 WHERE id = ?', [into]);
    });
    await _findClear(into);
    _onChanged(isUrgent: true);
  });

  @override
  Future<void> keepApart(PersonQuestion question) => _inTurn(() async {
    final PersonQuestion(:person, :other) = question;
    await _db.execute('INSERT OR IGNORE INTO different_person (one, other) VALUES (min(?1, ?2), max(?1, ?2))', [
      person,
      other,
    ]);
    _onChanged(isUrgent: true);
  });

  @override
  Future<Future<void> Function()> scatter(List<int> persons) => _inTurn(() async {
    final ids = [jsonEncode(persons)];
    const chosen = 'IN (SELECT value FROM json_each(?1))';
    final (rows, faces, notPerson, different) = await _db.writeTransaction((tx) async {
      final before = (
        await tx.getAll('SELECT id, name, clear, main_face FROM person WHERE id $chosen', ids),
        await tx.getAll('SELECT person, part, scattered, id FROM face WHERE person $chosen', ids),
        await tx.getAll('SELECT face_id, person FROM not_person WHERE person $chosen', ids),
        await tx.getAll('SELECT one, other FROM different_person WHERE one $chosen OR other $chosen', ids),
      );
      await tx.execute(
        'UPDATE face SET person = NULL, part = NULL, placed = 0, scattered = 1 WHERE person $chosen',
        ids,
      );
      await tx.execute('DELETE FROM not_person WHERE person $chosen', ids);
      await tx.execute('DELETE FROM different_person WHERE one $chosen OR other $chosen', ids);
      await tx.execute('DELETE FROM person WHERE id $chosen', ids);
      return before;
    });
    await _group();
    _onChanged(isUrgent: true);
    return () => _inTurn(() async {
      List<List<Object?>> values(List<Map<String, dynamic>> rows) => [for (final row in rows) row.values.toList()];
      await _db.writeTransaction((tx) async {
        await tx.executeBatch('INSERT INTO person (id, name, clear, main_face) VALUES (?, ?, ?, ?)', values(rows));
        await tx.executeBatch(
          'UPDATE face SET person = ?, part = ?, scattered = ?, placed = 1 WHERE id = ?',
          values(faces),
        );
        await tx.executeBatch('INSERT OR IGNORE INTO not_person (face_id, person) VALUES (?, ?)', values(notPerson));
        await tx.executeBatch('INSERT OR IGNORE INTO different_person (one, other) VALUES (?, ?)', values(different));
      });
      _onChanged(isUrgent: true);
    });
  });

  @override
  Future<void> setHidden(List<int> persons, {required bool isHidden}) => _inTurn(() async {
    await _db.execute('UPDATE person SET hidden = ? WHERE id IN (SELECT value FROM json_each(?))', [
      if (isHidden) 1 else 0,
      jsonEncode(persons),
    ]);
    _onChanged(isUrgent: true);
  });

  @override
  Future<FaceChoice> facesOf(int person) async {
    final (shown, parameters) = await _shown();
    final rows = await _db.getAll(
      'SELECT $_isMain AS is_main, $_pictureColumns FROM face JOIN photo ON photo.id = photo_id '
      'WHERE person = ? AND $shown ORDER BY quality DESC, face.id DESC',
      [person, ...parameters],
    );
    final faces = <int, FacePicture>{};
    FacePicture? chosen;
    for (final row in rows) {
      final face = _pictureOf(row);
      if (row['is_main'] == 1) {
        // A photo may show the person twice, as in a mirror.
        faces[face.photo.id.value] = chosen = face;
      } else {
        faces.putIfAbsent(face.photo.id.value, () => face);
      }
    }
    return FaceChoice(faces: faces.values.toList(), chosen: chosen);
  }

  @override
  Future<void> setMainFace(int person, PhotoId? photo) => _inTurn(() async {
    await _db.writeTransaction((tx) async {
      int? face;
      if (photo != null) {
        final found = await tx.getOptional(
          'SELECT id FROM face WHERE person = ? AND photo_id = ? ORDER BY quality DESC, id DESC LIMIT 1',
          [person, photo.value],
        );
        if (found == null) throw const FormatException('This person is not in the photo any more');
        face = found['id'] as int;
      }
      await tx.execute('UPDATE person SET main_face = ? WHERE id = ?', [face, person]);
    });
    _onChanged(isUrgent: true);
  });

  static const _facesIn = 'person = ? AND photo_id IN (SELECT value FROM json_each(?))';

  @override
  Future<void> remove(int person, List<PhotoId> photos) => _inTurn(() async {
    final ids = jsonEncode([for (final photo in photos) photo.value]);
    await _db.writeTransaction((tx) async {
      await tx.execute(
        'INSERT OR IGNORE INTO not_person (face_id, person) SELECT id, person FROM face WHERE $_facesIn',
        [person, ids],
      );
      // They may be somebody else.
      await tx.execute('UPDATE face SET person = NULL, placed = 0 WHERE $_facesIn', [person, ids]);
    });
    await _findClear(person);
    await _group();
    _onChanged(isUrgent: true);
  });

  @override
  Future<void> putBack(int person, List<PhotoId> photos) => _inTurn(() async {
    final values = [
      person,
      jsonEncode([for (final photo in photos) photo.value]),
    ];
    const removed =
        'id IN (SELECT face_id FROM not_person WHERE person = ?1) AND photo_id IN (SELECT value FROM json_each(?2))';
    await _db.writeTransaction((tx) async {
      final faces = await tx.execute('UPDATE face SET person = ?1, placed = 1 WHERE $removed RETURNING id', values);
      await tx.executeBatch('DELETE FROM not_person WHERE person = ? AND face_id = ?', [
        for (final row in faces) [person, row['id']],
      ]);
    });
    await _findClear(person);
    _onChanged(isUrgent: true);
  });

  /// Looks again whether enough faces of [person] match closely, after some came or went.
  Future<void> _findClear(int person) async {
    final isClear = await _db.readLock((tx) => tx.computeWithDatabase(_isClear(person)));
    await _db.execute('UPDATE person SET clear = ? WHERE id = ?', [isClear ? 1 : 0, person]);
  }

  static Future<bool> Function(CommonDatabase) _isClear(int person) => (db) async {
    final parts = <Object?, List<Float32List>>{};
    for (final [part, vector] in db.select(
      'SELECT part, vector FROM face WHERE person = ? AND version = $facesVersion',
      [person],
    ).rows) {
      parts.putIfAbsent(part, () => []).add(_vectorOf(vector));
    }
    return isClearPerson(parts.values);
  };
}

/// Gives the copy [to] of the photo [from] its faces, with their persons and what the user decided (AUT-16).
Future<void> copyFaces(SqliteWriteContext tx, {required int from, required int to}) async {
  await tx.execute(
    'INSERT INTO face (photo_id, x1, y1, x2, y2, aspect, quality, vector, version, person, part, placed, scattered) '
    'SELECT ?, x1, y1, x2, y2, aspect, quality, vector, version, person, part, placed, scattered FROM face WHERE photo_id = ?',
    [to, from],
  );
  await tx.execute(
    'INSERT OR IGNORE INTO not_person (face_id, person) SELECT copy.id, not_person.person FROM not_person '
    'JOIN face ON face.id = face_id JOIN face AS copy ON copy.x1 = face.x1 AND copy.y1 = face.y1 '
    'WHERE face.photo_id = ? AND copy.photo_id = ?',
    [from, to],
  );
}

/// Removes the faces of photos that are not in the library any more, and persons without a face or a name.
Future<void> deleteLostFaces(SqliteWriteContext tx) async {
  await tx.execute('DELETE FROM face WHERE photo_id NOT IN (SELECT id FROM photo)');
  await tx.execute('DELETE FROM not_person WHERE face_id NOT IN (SELECT id FROM face)');
  await tx.execute(
    'DELETE FROM person WHERE name IS NULL AND id NOT IN (SELECT person FROM face WHERE person IS NOT NULL)',
  );
  const lost = 'NOT IN (SELECT id FROM person)';
  await tx.execute('DELETE FROM not_person WHERE person $lost');
  await tx.execute('DELETE FROM different_person WHERE one $lost OR other $lost');
}
