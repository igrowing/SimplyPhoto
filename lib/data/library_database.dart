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
  );
