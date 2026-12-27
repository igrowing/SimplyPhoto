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
  );
