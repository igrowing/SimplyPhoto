import 'dart:async';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/metadata_rows.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// Reads the metadata of files. Replaced in tests.
typedef MetadataFileReader = Future<List<MetadataResult>> Function(List<String> paths);

/// Formats the app does not read itself, whose date the system takes from the file.
bool _hasIndexDate(MediaRow row) => row.isVideo || !const {'image/gif', 'image/bmp'}.contains(row.mimeType);

/// Keeps the library in step with the system media index and the metadata in the files (5.2).
class LibraryUpdater {
  /// Creates the updater. It does nothing until [start].
  LibraryUpdater({
    required this._db,
    required this._index,
    required this._access,
    this._readFiles = readMetadataFiles,
    this._now = DateTime.now,
  });

  static final _log = Logger('LibraryUpdater');
  static const _burst = Duration(milliseconds: 500);
  static const _refreshInterval = Duration(seconds: 5);
  static const _firstPage = 200;
  static const _pageSize = 1000;
  static const _metadataBatch = 200;

  final SqliteDatabase _db;
  final MediaIndex _index;
  final AccessService _access;
  final MetadataFileReader _readFiles;
  final DateTime Function() _now;

  final _changes = StreamController<void>.broadcast();
  bool _isReading = true;
  StreamSubscription<void>? _subscription;
  Timer? _burstTimer;
  Future<void>? _running;
  bool _again = false;
  int _waiting = 0;
  bool _hasFailed = false;
  bool _disposed = false;
  final _sinceRefresh = Stopwatch();

  /// Fires after the library changed, while it fills at most every 5 seconds (LIB-7).
  Stream<void> get changes => _changes.stream;

  /// Whether photos are being read. True from the beginning until the first update is complete.
  bool get isReading => _isReading;

  /// Begins to follow the system media index.
  void start() {
    _subscription ??= _index.changes.listen((_) {
      // Bursts of changes are handled together (LIB-5).
      _burstTimer?.cancel();
      _burstTimer = Timer(_burst, () => unawaited(update()));
    }, onError: (Object e, StackTrace s) => _log.warning('Changes of the media index are not reported', e, s));
  }

  /// Brings the library up to date. Calls during an update lead to one more after it.
  Future<void> update() {
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  /// Reads all photos again, as if none had been seen (LIB-19). What the user entered is kept (LIB-17).
  ///
  /// Throws a [StateError] if that failed. The reason is in the log.
  Future<void> rebuild() async {
    await _db.writeTransaction((tx) async {
      await tx.execute("DELETE FROM setting WHERE key = 'index.state'");
      await tx.execute('UPDATE photo SET metadata_read = 0');
    });
    await update();
    if (_hasFailed) throw StateError('The library could not be read again');
  }

  /// Runs [work], which changes files and the library together, while no update runs. An update follows.
  Future<T> exclusive<T>(Future<T> Function() work) async {
    _waiting++;
    // Several may wait, and only one goes on.
    while (_running != null) {
      await _running;
    }
    _waiting--;
    final done = Completer<void>();
    _running = done.future;
    try {
      return await work();
    } finally {
      _running = null;
      done.complete();
      unawaited(update());
    }
  }

  Future<void> _loop() async {
    do {
      _again = false;
      _hasFailed = false;
      try {
        await _updateOnce();
      }
      // The outer edge of the background task.
      // ignore: avoid_catches_without_on_clauses
      catch (e, s) {
        _hasFailed = true;
        if (!_disposed) _log.severe('The library could not be updated', e, s);
      }
    } while (_again && !_disposed && _waiting == 0);
    _isReading = false;
    if (!_disposed) _changes.add(null);
  }

  Future<void> _updateOnce() async {
    final access = (await _access.state()).level;
    // Without permission nothing can be concluded about photos (PRM-6).
    if (access == AccessLevel.none || _disposed) return;
    _sinceRefresh
      ..reset()
      ..start();
    // The version is read first: a change during the reading is then noticed next time.
    final version = await _index.version();
    // Which photos the user selected is not part of the version, so a partial index is always read (PRM-5).
    final state = version == null || access == AccessLevel.partial ? null : '${access.name} $version';
    final known = await _db.getOptional("SELECT value FROM setting WHERE key = 'index.state'");
    if (state == null || known == null || known['value'] != state) {
      _isReading = true;
      await _readIndex();
      if (_disposed) return;
      await _db.execute("INSERT OR REPLACE INTO setting (key, value) VALUES ('index.state', ?)", [state ?? '']);
    }
    await _readMetadata();
  }

  Future<void> _readIndex() async {
    final last = await _db.get('SELECT coalesce(max(seen), 0) AS seen FROM photo');
    final run = (last['seen'] as int) + 1;
    var isFirst = true;
    await for (final page in _pages()) {
      if (_disposed) return;
      final rows = [
        for (final row in page)
          if (!isServingFile(row.path)) _values(row, run),
      ];
      await _db.executeBatch(_upsert, rows);
      _changed(now: isFirst);
      isFirst = false;
    }
    if (_disposed) return;
    // Not deleted: a photo may return, with a memory card or a permission, and is then known again.
    await _db.execute('UPDATE photo SET missing_since = ? WHERE seen < ? AND missing_since IS NULL', [
      _now().millisecondsSinceEpoch ~/ 1000,
      run,
    ]);
    _changed(now: true);
  }

  /// A small first page, so that photos appear at once (STA-2).
  Stream<List<MediaRow>> _pages() async* {
    await for (final page in _index.read(pageSize: _pageSize)) {
      if (page.length > _firstPage) {
        yield page.sublist(0, _firstPage);
        yield page.sublist(_firstPage);
      } else {
        yield page;
      }
    }
  }

  static const _upsert = '''
    INSERT INTO photo (media_id, volume, path, folder, kind, mime_type, size, width, height, duration, modified,
      index_taken, taken, seen)
    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?12, ?13)
    ON CONFLICT (volume, path) DO UPDATE SET
      media_id = ?1, path = ?3, folder = ?4, kind = ?5, mime_type = ?6, size = ?7, width = ?8, height = ?9,
      duration = ?10, index_taken = ?12, seen = ?13, missing_since = NULL,
      metadata_read = CASE WHEN modified = ?11 AND size IS ?7 THEN metadata_read ELSE 0 END, modified = ?11''';

  static List<Object?> _values(MediaRow row, int run) {
    final folder = p.posix.dirname(row.path);
    return [
      row.mediaId,
      row.volume,
      row.path,
      folder == '.' ? '' : folder,
      row.isVideo ? PhotoKind.video.index : PhotoKind.image.index,
      row.mimeType,
      row.size,
      row.width,
      row.height,
      row.duration,
      // The index lists new files before it knows their date.
      row.modified ?? 0,
      if (row.taken case final taken? when taken > 0 && _hasIndexDate(row)) _wallClock(taken) else null,
      run,
    ];
  }

  /// The system gives an instant. The app keeps the time a clock showed there, as photos do.
  static int _wallClock(int milliseconds) {
    final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
    return milliseconds + time.timeZoneOffset.inMilliseconds;
  }

  /// Reads the files that are new or changed, newest first (LIB-8, LIB-11).
  Future<void> _readMetadata() async {
    final roots = await _index.volumes();
    // Files that cannot be opened now are left for the next update, so this pass goes strictly downwards.
    (int, int)? after;
    // What is left is read after a waiting command of the user.
    while (!_disposed && _waiting == 0) {
      final (modified, id) = after ?? (1 << 62, 0);
      final rows = await _db.getAll(
        'SELECT id, volume, path, kind, index_taken, modified, known, taken_entered, $metadataColumns FROM photo '
        'WHERE metadata_read = 0 AND missing_since IS NULL AND (modified, id) < (?, ?) '
        'ORDER BY modified DESC, id DESC LIMIT $_metadataBatch',
        [modified, id],
      );
      if (rows.isEmpty) break;
      _isReading = true;
      after = (rows.last['modified'] as int, rows.last['id'] as int);
      final readable = [
        for (final row in rows)
          if (roots.containsKey(row['volume'])) row,
      ];
      final results = await _readFiles([
        for (final row in readable)
          if (row['kind'] == PhotoKind.image.index) p.posix.join(roots[row['volume']] ?? '', row['path'] as String),
      ]);
      final next = results.iterator;
      final updates = <(int, PhotoMetadata)>[];
      for (final row in readable) {
        final indexTaken = row['index_taken'] as int?;
        // What the file does not say any more is kept (LIB-16). Before the first reading there is only the index.
        final isKnown = row['known'] == 1;
        final before = isKnown ? metadataOf(row) : const PhotoMetadata();
        var metadata = row['taken_entered'] == 1
            ? before
            : const MetadataChange(date: SetDate(null))
                  .applyTo(before)
                  .orElse(
                    PhotoMetadata(
                      taken: indexTaken == null ? null : DateTime.fromMillisecondsSinceEpoch(indexTaken, isUtc: true),
                    ),
                  );
        if (row['kind'] == PhotoKind.image.index) {
          next.moveNext();
          switch (next.current) {
            case MetadataUnreadable(:final reason):
              _log.warning('A photo could not be opened: $reason');
              continue;
            case MetadataDamaged(:final reason):
              _log.info('A photo has damaged metadata: $reason');
              metadata = before;
            case MetadataFound(metadata: final found?):
              // The photo itself decides, also that there is no date (LIB-11, LIB-12).
              metadata = mergeMetadata(found, before);
            case MetadataFound():
              break;
          }
        }
        updates.add((row['id'] as int, metadata));
      }
      await _db.writeTransaction((tx) => saveMetadata(tx, updates));
      _changed(now: rows.length < _metadataBatch);
    }
  }

  void _changed({required bool now}) {
    if (_disposed || !now && _sinceRefresh.elapsed < _refreshInterval) return;
    _sinceRefresh.reset();
    _changes.add(null);
  }

  /// Stops following the media index and ends a running update at a safe point.
  Future<void> dispose() async {
    _disposed = true;
    _burstTimer?.cancel();
    await _subscription?.cancel();
    await _running;
    await _changes.close();
  }
}
