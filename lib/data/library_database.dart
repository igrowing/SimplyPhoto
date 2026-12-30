import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite_async/sqlite_async.dart';

final _log = Logger('LibraryDatabase');

const _notADatabase = 26;
const _corrupt = 11;

/// Opens the library at [path]. A damaged one is set aside and replaced by an empty one, which the updater fills
/// again (LIB-18); [onRebuilt] is then called.
Future<SqliteDatabase> openLibraryDatabase(String path, {required void Function() onRebuilt}) async {
  try {
    return await _open(path);
  } on SqliteException catch (e, s) {
    if (e.resultCode != _notADatabase && e.resultCode != _corrupt) rethrow;
    _log.severe('The library is damaged and is rebuilt', e, s);
    for (final suffix in ['', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) await file.rename('$path.damaged$suffix');
    }
    onRebuilt();
    return _open(path);
  }
}

Future<SqliteDatabase> _open(String path) async {
  final database = SqliteDatabase(path: path);
  try {
    await _migrations.migrate(database);
    return database;
  } on SqliteException {
    await database.close();
    rethrow;
  }
}

/// Schema versions. A released one is never changed, only followed by another.
final _migrations = SqliteMigrations()
  ..add(
    SqliteMigration(1, (tx) async {
      // taken: wall clock time in milliseconds, as if it were UTC. index_taken: the same from the media index.
      // modified: seconds, 0 while the media index does not know it.
      // metadata_read: 1 once the file itself was read. missing_since: seconds; the file is not there now.
      await tx.execute('''
        CREATE TABLE photo (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          media_id INTEGER NOT NULL,
          volume TEXT NOT NULL,
          path TEXT NOT NULL COLLATE NOCASE,
          folder TEXT NOT NULL COLLATE NOCASE,
          kind INTEGER NOT NULL,
          mime_type TEXT,
          size INTEGER,
          width INTEGER,
          height INTEGER,
          duration INTEGER,
          modified INTEGER NOT NULL,
          index_taken INTEGER,
          taken INTEGER,
          latitude REAL,
          longitude REAL,
          rating INTEGER,
          metadata_read INTEGER NOT NULL DEFAULT 0,
          seen INTEGER NOT NULL,
          missing_since INTEGER,
          UNIQUE (volume, path)
        )''');
      await tx.execute('CREATE INDEX photo_folder ON photo (folder, taken) WHERE missing_since IS NULL');
      await tx.execute('CREATE INDEX photo_unread ON photo (modified) WHERE metadata_read = 0');
      await tx.execute('CREATE TABLE setting (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID');
    }),
  )
  ..add(
    SqliteMigration(2, (tx) async {
      // known: 1 once the file was ever read, so that its values are more than those of the media index.
      // taken_entered: 1 if the user entered the date and the file cannot hold it.
      // marks: 1 favourite, 2 other tags, 3 both.
      await tx.execute('ALTER TABLE photo ADD COLUMN title TEXT');
      await tx.execute('ALTER TABLE photo ADD COLUMN description TEXT');
      await tx.execute('ALTER TABLE photo ADD COLUMN known INTEGER NOT NULL DEFAULT 0');
      await tx.execute('ALTER TABLE photo ADD COLUMN taken_entered INTEGER NOT NULL DEFAULT 0');
      await tx.execute('ALTER TABLE photo ADD COLUMN marks INTEGER NOT NULL DEFAULT 0');
      await tx.execute('''
        CREATE TABLE photo_tag (
          photo_id INTEGER NOT NULL,
          tag TEXT NOT NULL COLLATE NOCASE,
          PRIMARY KEY (photo_id, tag)
        ) WITHOUT ROWID''');
      await tx.execute('CREATE INDEX photo_tag_tag ON photo_tag (tag)');
      await tx.execute('CREATE INDEX photo_marks ON photo (marks) WHERE marks > 0');
      // Titles, descriptions and tags were not read before.
      await tx.execute('UPDATE photo SET known = metadata_read, metadata_read = 0');
    }),
  )
  ..add(
    SqliteMigration(3, (tx) async {
      // media_id: 0 while the media index does not know the file, which is then reached by its path.
      // origin: path before the photo was deleted, NULL if it is not in the recycle bin.
      // expires: when it is deleted for good, in seconds.
      await tx.execute('ALTER TABLE photo ADD COLUMN origin TEXT COLLATE NOCASE');
      await tx.execute('ALTER TABLE photo ADD COLUMN expires INTEGER');
      await tx.execute('CREATE INDEX photo_bin ON photo (expires) WHERE origin IS NOT NULL');
      // The index is read again, as photos in the recycle bin were left out before.
      await tx.execute("DELETE FROM setting WHERE key = 'index.state'");
    }),
  )
  ..add(
    SqliteMigration(4, (tx) async {
      // town: number in the place list, -1 if none is near, NULL if that was not looked up.
      // address: id of the street address, NULL if it is not known.
      await tx.execute('ALTER TABLE photo ADD COLUMN town INTEGER');
      await tx.execute('ALTER TABLE photo ADD COLUMN address INTEGER');
      await tx.execute('''
        CREATE TABLE address (
          id INTEGER PRIMARY KEY,
          latitude REAL NOT NULL,
          longitude REAL NOT NULL,
          text TEXT NOT NULL
        )''');
      await tx.execute('CREATE INDEX address_position ON address (latitude, longitude)');
      await tx.execute('CREATE INDEX photo_position ON photo (latitude, longitude) WHERE latitude IS NOT NULL');
      await tx.execute('CREATE INDEX photo_without_town ON photo (id) WHERE town IS NULL AND latitude IS NOT NULL');
    }),
  )
  ..add(
    SqliteMigration(5, (tx) async {
      // labels: what was recognized, with spaces between, empty for nothing, NULL if it is not known.
      // label_state: number of failed attempts, or 9 once the photo was looked at.
      await tx.execute('ALTER TABLE photo ADD COLUMN labels TEXT');
      await tx.execute('ALTER TABLE photo ADD COLUMN label_state INTEGER NOT NULL DEFAULT 0');
      await tx.execute('CREATE INDEX photo_without_labels ON photo (label_state, modified) WHERE label_state < 3');
    }),
  )
  ..add(
    SqliteMigration(6, (tx) async {
      // face_state: as label_state.
      await tx.execute('ALTER TABLE photo ADD COLUMN face_state INTEGER NOT NULL DEFAULT 0');
      // clear: 1 if enough faces match closely.
      await tx.execute('''
        CREATE TABLE person (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT,
          clear INTEGER NOT NULL DEFAULT 0
        )''');
      // x1 to y2: place in the upright photo, whose width divided by its height is aspect.
      // version: of the models that made the vector. person: NULL if nobody is known.
      // placed: 1 once the face was compared with the others.
      await tx.execute('''
        CREATE TABLE face (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          photo_id INTEGER NOT NULL,
          x1 REAL NOT NULL,
          y1 REAL NOT NULL,
          x2 REAL NOT NULL,
          y2 REAL NOT NULL,
          aspect REAL NOT NULL,
          quality REAL NOT NULL,
          vector BLOB NOT NULL,
          version INTEGER NOT NULL,
          person INTEGER,
          placed INTEGER NOT NULL DEFAULT 0
        )''');
      await tx.execute('CREATE INDEX face_photo ON face (photo_id)');
      await tx.execute('CREATE INDEX face_person ON face (person, photo_id) WHERE person IS NOT NULL');
      await tx.execute('CREATE INDEX face_new ON face (version) WHERE placed = 0');
      // What the user decided: a face is not that person, and two persons are not the same (the lower number is one).
      await tx.execute('''
        CREATE TABLE not_person (
          face_id INTEGER NOT NULL,
          person INTEGER NOT NULL,
          PRIMARY KEY (face_id, person)
        ) WITHOUT ROWID''');
      await tx.execute('''
        CREATE TABLE different_person (
          one INTEGER NOT NULL,
          other INTEGER NOT NULL,
          PRIMARY KEY (one, other)
        ) WITHOUT ROWID''');
    }),
  )
  ..add(
    SqliteMigration(7, (tx) async {
      // part: number of the person the face belonged to before the user merged them, NULL for the first one.
      await tx.execute('ALTER TABLE face ADD COLUMN part INTEGER');
    }),
  )
  ..add(
    SqliteMigration(8, (tx) async {
      // scattered: 1 if the user said that the face was wrongly grouped.
      await tx.execute('ALTER TABLE face ADD COLUMN scattered INTEGER NOT NULL DEFAULT 0');
      // The rules for groups are new. Persons the user decided something about stay as they are.
      await tx.execute('''
        UPDATE face SET person = NULL, placed = 0 WHERE person IS NULL OR person IN (
          SELECT id FROM person WHERE name IS NULL
            AND id NOT IN (SELECT person FROM face WHERE part IS NOT NULL AND person IS NOT NULL)
            AND id NOT IN (SELECT person FROM not_person))''');
      const lost = 'NOT IN (SELECT person FROM face WHERE person IS NOT NULL)';
      await tx.execute('DELETE FROM person WHERE name IS NULL AND id $lost');
      await tx.execute('DELETE FROM different_person WHERE one $lost OR other $lost');
    }),
  )
  ..add(
    // The rule for clear is another one. NULL is not allowed, so 2 says that the person has to be looked at again.
    SqliteMigration(9, (tx) async => tx.execute('UPDATE person SET clear = 2')),
  )
  ..add(
    SqliteMigration(10, (tx) async {
      // hidden: 1 if the user does not want to see the album of the person.
      await tx.execute('ALTER TABLE person ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0');
    }),
  )
  ..add(
    SqliteMigration(11, (tx) async {
      // main_face: id of the face the user chose for the tile, NULL if the app chooses. It only counts while that face
      // belongs to the person, so that "Undo" brings the choice back.
      await tx.execute('ALTER TABLE person ADD COLUMN main_face INTEGER');
    }),
  )
  ..add(
    SqliteMigration(12, (tx) async {
      // stopped_at: where a video goes on, in milliseconds, NULL for its beginning.
      await tx.execute('ALTER TABLE photo ADD COLUMN stopped_at INTEGER');
    }),
  )
  ..add(
    SqliteMigration(13, (tx) async {
      // motion: 1 if a clip is inside the photo.
      await tx.execute('ALTER TABLE photo ADD COLUMN motion INTEGER NOT NULL DEFAULT 0');
      // Nobody looked for clips before, so photos that may have one are read again.
      await tx.execute(
        'UPDATE photo SET metadata_read = 0 '
        "WHERE kind = 0 AND (mime_type IS NULL OR mime_type IN ('image/jpeg', 'image/jpg', 'image/heic', 'image/heif'))",
      );
    }),
  )
  ..add(
    SqliteMigration(14, (tx) async {
      // The clips of Huawei and Honor were not found before.
      await tx.execute(
        'UPDATE photo SET metadata_read = 0 WHERE kind = 0 AND motion = 0 '
        "AND (mime_type IS NULL OR mime_type IN ('image/jpeg', 'image/jpg', 'image/heic', 'image/heif'))",
      );
    }),
  );
