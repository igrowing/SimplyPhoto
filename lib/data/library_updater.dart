import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/metadata_rows.dart';
import 'package:simplyphoto/data/people_store.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:simplyphoto/platform/photo_files.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// Reads the metadata of files. Replaced in tests.
typedef MetadataFileReader = Future<List<MetadataResult>> Function(List<String> paths);

/// Finds the paths below a root whose files are gone. Replaced in tests.
typedef MissingFileFinder = Future<Set<String>> Function(String root, List<String> paths);

/// Formats the app does not read itself, whose date the system takes from the file.
bool _hasIndexDate(MediaRow row) => row.isVideo || !const {'image/gif', 'image/bmp'}.contains(row.mimeType);

/// Keeps the library in step with the system media index and the metadata in the files (5.2).
class LibraryUpdater {
  /// Creates the updater. It does nothing until [start].
  LibraryUpdater({
    required this._db,
    required this._index,
    required this._access,
    required this._bin,
    this._places,
    this._updateElsewhere,
    this._playsAvi = true,
    this._readFiles = readMetadataFiles,
    this._findMissing = missingFiles,
    this._now = DateTime.now,
  });

  static final _log = Logger('LibraryUpdater');
  static const _burst = Duration(milliseconds: 500);
  static const _refreshInterval = Duration(seconds: 5);
  static const _firstPage = 200;
  static const _pageSize = 1000;
  static const _metadataBatch = 200;
  static const _townBatch = 5000;
  static const _labelMemory = Duration(days: 30);

  final SqliteDatabase _db;
  final MediaIndex _index;
  final AccessService _access;
  final RecycleBin _bin;
  final PlaceFinder? _places;

  /// Lets another part of the app update the same library, if there is one. Returns whether it did.
  final Future<bool> Function()? _updateElsewhere;

  /// Whether the phone plays AVI videos. If not, they are left out (LIB-24).
  final bool _playsAvi;
  final MetadataFileReader _readFiles;
  final MissingFileFinder _findMissing;
  final DateTime Function() _now;

  final _changes = StreamController<void>.broadcast();
  bool _isReading = true;
  bool _isFilled = false;
  StreamSubscription<void>? _subscription;
  Timer? _burstTimer;
  Future<void>? _running;
  bool _again = false;
  int _waiting = 0;

  /// Whether the index was not read to its end, as a command of the user came first.
  bool _isCutShort = false;
  bool _hasFailed = false;
  bool _disposed = false;
  final _sinceRefresh = Stopwatch();

  /// Fires after the library changed, while it fills at most every 5 seconds (LIB-7).
  Stream<void> get changes => _changes.stream;

  /// Whether photos are being read. True from the beginning until the first update is complete.
  bool get isReading => _isReading;

  /// Whether the photos of the phone are being read for the first time. Later updates find only what has changed.
  bool get isFilling => _isReading && !_isFilled;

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
    // The update after the command goes on. Beginning one here could keep the command waiting.
    if (_isCutShort) await changes.firstWhere((_) => !_isCutShort, orElse: () {});
    if (_hasFailed) throw StateError('The library could not be read again');
  }

  /// Runs [work], which changes files and the library together, while no update runs. An update follows.
  ///
  /// A running update stops at the next safe point, so that the user does not wait for it (OPS-11).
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
        _isCutShort = !await _updateOnce();
      }
      // The outer edge of the background task.
      // ignore: avoid_catches_without_on_clauses
      catch (e, s) {
        _hasFailed = true;
        _isCutShort = false;
        if (!_disposed) _log.severe('The library could not be updated', e, s);
      }
    } while (_again && !_mustStop);
    _isReading = _isCutShort;
    if (!_disposed) _changes.add(null);
  }

  /// Returns whether the whole index was read, if that was needed.
  Future<bool> _updateOnce() async {
    if (await _updateElsewhere?.call() ?? false) return true;
    final access = (await _access.state()).level;
    // Without permission nothing can be concluded about photos (PRM-6).
    if (access == AccessLevel.none || _disposed) return true;
    _sinceRefresh
      ..reset()
      ..start();
    // The version is read first: a change during the reading is then noticed next time.
    final version = await _index.version();
    // Which photos the user selected is not part of the version, so a partial index is always read (PRM-5).
    final content = access == AccessLevel.partial ? null : version ?? await _index.fingerprint();
    final state = content == null ? null : '${access.name} $content $_rules';
    final known = await _db.getOptional("SELECT value FROM setting WHERE key = 'index.state'");
    await _findFilled(wasRead: known != null);
    if (state == null || known?['value'] != state || version == null && await _hasDiskChanged()) {
      _isReading = true;
      if (!await _readIndex()) return false;
      await _db.execute("INSERT OR REPLACE INTO setting (key, value) VALUES ('index.state', ?)", [state ?? '']);
    }
    await _readMetadata();
    await _findTowns();
    if (!_mustStop) _isFilled = true;
    return true;
  }

  /// Notices at the start that an earlier run of the app has read all photos.
  Future<void> _findFilled({required bool wasRead}) async {
    if (_isFilled || !wasRead) return;
    final unread = await _db.getOptional(
      'SELECT 1 FROM photo WHERE metadata_read = 0 AND missing_since IS NULL LIMIT 1',
    );
    if (unread != null) return;
    _isFilled = true;
    _changed(now: true);
  }

  /// Whether files came or went that an unchanged index does not tell about. Android 10 keeps entries of files that are
  /// gone (LIB-9), and has no recycle bin, so the app looks after its own.
  Future<bool> _hasDiskChanged() async {
    final (roots, rows) = await (
      _index.volumes(),
      _db.getAll('SELECT volume, path FROM photo WHERE missing_since IS NULL'),
    ).wait;
    for (final MapEntry(key: volume, value: root) in roots.entries) {
      final known = {
        for (final row in rows)
          if (row['volume'] == volume) row['path'] as String,
      };
      if ((await _findMissing(root, known.toList())).isNotEmpty) return true;
      for (final (:path, size: _, modified: _) in await _bin.unlisted(root)) {
        if (!known.contains(path) && binnedFileOf(path) != null && kindOfFile(path) != null) return true;
      }
    }
    return false;
  }

  /// Raised when other files of the same index belong into the library. The index is then read again.
  static const _rules = 2;

  static const _stampKey = 'places.stamp';

  /// Gives the photos with a position their town (AUT-19).
  Future<void> _findTowns() async {
    final places = _places;
    if (places == null) return;
    final stamp = await places.stamp();
    final known = await _db.getOptional('SELECT value FROM setting WHERE key = ?', [_stampKey]);
    if (known?['value'] != stamp) {
      await _db.writeTransaction((tx) async {
        await tx.execute('UPDATE photo SET town = NULL WHERE town IS NOT NULL');
        await tx.execute('INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)', [_stampKey, stamp]);
      });
    }
    var hasFound = false;
    // An update follows after a waiting command of the user.
    while (!_mustStop) {
      final rows = await _db.getAll(
        'SELECT id, latitude, longitude FROM photo WHERE town IS NULL AND latitude IS NOT NULL LIMIT $_townBatch',
      );
      if (rows.isEmpty) break;
      final photos = PhotoPositions(
        ids: Int64List.fromList([for (final row in rows) row['id'] as int]),
        latitudes: Float64List.fromList([for (final row in rows) row['latitude'] as double]),
        longitudes: Float64List.fromList([for (final row in rows) row['longitude'] as double]),
      );
      final towns = await places.nearestTowns(photos);
      await _db.executeBatch('UPDATE photo SET town = ? WHERE id = ? AND latitude IS ? AND longitude IS ?', [
        for (final (i, town) in towns.indexed) [town ?? -1, photos.ids[i], photos.latitudes[i], photos.longitudes[i]],
      ]);
      hasFound = true;
    }
    if (hasFound) _changed(now: true);
  }

  /// Whether an update stops here. The next one begins again.
  bool get _mustStop => _disposed || _waiting > 0;

  /// Returns whether it came to the end.
  Future<bool> _readIndex() async {
    final last = await _db.get('SELECT coalesce(max(seen), 0) AS seen FROM photo');
    final run = (last['seen'] as int) + 1;
    // Photos in the bin, which another app may have restored.
    final binned = {
      for (final row in await _db.getAll('SELECT volume, origin FROM photo WHERE origin IS NOT NULL'))
        _keyOf(row['volume'] as String, row['origin'] as String),
    };
    final roots = await _index.volumes();
    var isFirst = true;
    await for (final page in _pages()) {
      if (_mustStop) return false;
      final listed = <(MediaRow, BinnedFile?)>[];
      final late = <List<Object?>>[];
      final gone = await _goneFiles(page, roots);
      if (_mustStop) return false;
      for (final row in page) {
        final file = binnedFileOf(row.path);
        // The index lists files that are gone, some phones for years. The disk decides (LIB-9).
        if (gone.contains((row.volume, row.path))) {
          // A photo that is in the bin now, as the index is late (OPS-9).
          if (binned.contains(_keyOf(row.volume, row.path))) late.add([run, row.volume, row.path, row.mediaId]);
          continue;
        }
        // One that expires without such a name is still being written.
        if (row.expires == null || file != null) listed.add((row, file));
      }
      final rows = [
        for (final (row, file) in listed)
          // A document that is in the bin already can still be restored.
          if (!isServingFile(file?.origin ?? row.path) &&
              (file != null || !isLeftOut(row.path, row.mimeType, playsAvi: _playsAvi)))
            _values(row, run, file),
      ];
      await _db.executeBatch('UPDATE photo SET seen = ? WHERE volume = ? AND origin = ? AND media_id = ?', late);
      // A photo another app deleted or restored keeps everything known about it (LIB-17).
      await _db.executeBatch(_followIntoBin, [
        for (final (row, file) in listed)
          if (file != null) [row.path, _folderOf(row.path), file.origin, row.volume, row.mediaId],
      ]);
      await _db.executeBatch(_followOutOfBin, [
        for (final (row, file) in listed)
          if (file == null && binned.contains(_keyOf(row.volume, row.path)))
            [row.path, _folderOf(row.path), row.volume, row.mediaId],
      ]);
      await _db.executeBatch(_upsert, rows);
      _changed(now: isFirst);
      isFirst = false;
    }
    if (_mustStop) return false;
    await _readUnlisted(run);
    // Not deleted: a photo may return, with a memory card or a permission, and is then known again.
    await _db.execute('UPDATE photo SET missing_since = ? WHERE seen < ? AND missing_since IS NULL', [
      _now().millisecondsSinceEpoch ~/ 1000,
      run,
    ]);
    // A photo that comes back later is recognized again (AUT-17).
    final forgotten = [_now().subtract(_labelMemory).millisecondsSinceEpoch ~/ 1000];
    await _db.writeTransaction((tx) async {
      await tx.execute(
        'UPDATE photo SET labels = NULL, label_state = 0 WHERE label_state > 0 AND missing_since < ?',
        forgotten,
      );
      await tx.execute('UPDATE photo SET face_state = 0 WHERE face_state > 0 AND missing_since < ?', forgotten);
      await tx.execute('DELETE FROM face WHERE photo_id IN (SELECT id FROM photo WHERE missing_since < ?)', forgotten);
      await deleteLostFaces(tx);
    });
    _changed(now: true);
    return true;
  }

  /// Volume and path of the photos in [page] that are not on the disk. Those in the system's bin are its own matter.
  Future<Set<(String, String)>> _goneFiles(List<MediaRow> page, Map<String, String> roots) async => {
    for (final MapEntry(key: volume, value: root) in roots.entries)
      for (final path in await _findMissing(root, [
        for (final row in page)
          if (row.volume == volume && binnedFileOf(row.path) == null) row.path,
      ]))
        (volume, path),
  };

  /// Finds the photos the index does not know: those in the app's own bin, and those it has not read yet.
  Future<void> _readUnlisted(int run) async {
    final roots = await _index.volumes();
    for (final MapEntry(key: volume, value: root) in roots.entries) {
      final files = await _bin.unlisted(root);
      final known = files.isEmpty
          ? const <String>{}
          : {
              for (final row in await _db.getAll(
                'SELECT path FROM photo WHERE volume = ? AND media_id = 0 AND origin IS NOT NULL',
                [volume],
              ))
                row['path'] as String,
            };
      // The app was killed while it deleted a photo.
      final lost = <List<Object?>>[];
      for (final (:path, :size, modified: _) in files) {
        final file = known.contains(path) ? null : binnedFileOf(path);
        if (file == null || await File(p.posix.join(root, file.origin)).exists()) continue;
        lost.add([path, _folderOf(path), file.origin, file.expires, volume, size]);
      }
      await _db.executeBatch(_followIntoOwnBin, lost);
      await _db.executeBatch(_upsertUnlisted, [
        for (final (:path, :size, :modified) in files)
          if ((binnedFileOf(path), kindOfFile(path)) case (final file?, final kind?))
            [volume, path, _folderOf(path), kind.index, size, modified, file.origin, file.expires, run],
      ]);
    }
    final waiting = await _db.getAll(
      'SELECT id, volume, path FROM photo WHERE media_id = 0 AND missing_since IS NULL AND seen < ?',
      [run],
    );
    final there = <List<Object?>>[];
    for (final row in waiting) {
      final root = roots[row['volume']];
      if (root != null && await File(p.posix.join(root, row['path'] as String)).exists()) there.add([run, row['id']]);
    }
    await _db.executeBatch('UPDATE photo SET seen = ? WHERE id = ?', there);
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
      index_taken, taken, seen, origin, expires)
    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?12, ?13, ?14, ?15)
    ON CONFLICT (volume, path) DO UPDATE SET
      media_id = ?1, path = ?3, folder = ?4, kind = ?5, mime_type = ?6, size = ?7, width = ?8, height = ?9,
      duration = ?10, index_taken = ?12, seen = ?13, missing_since = NULL,
      origin = CASE WHEN ?14 IS NULL THEN NULL ELSE coalesce(origin, ?14) END, expires = ?15,
      metadata_read = CASE WHEN modified = ?11 AND size IS ?7 THEN metadata_read ELSE 0 END,
      label_state = CASE WHEN modified IN (0, ?11) AND size IS ?7 THEN label_state ELSE 0 END,
      face_state = CASE WHEN modified IN (0, ?11) AND size IS ?7 THEN face_state ELSE 0 END,
      stopped_at = CASE WHEN modified IN (0, ?11) AND size IS ?7 THEN stopped_at END, modified = ?11''';

  static const _upsertUnlisted = '''
    INSERT INTO photo (media_id, volume, path, folder, kind, size, modified, origin, expires, seen)
    VALUES (0, ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
    ON CONFLICT (volume, path) DO UPDATE SET
      media_id = 0, origin = ?7, expires = ?8, seen = ?9, missing_since = NULL''';

  static const _followIntoBin = '''
    UPDATE OR IGNORE photo SET path = ?1, folder = ?2, origin = ?3
    WHERE volume = ?4 AND path = ?3 AND media_id = ?5 AND origin IS NULL''';

  static const _followIntoOwnBin = '''
    UPDATE OR IGNORE photo SET path = ?1, folder = ?2, origin = ?3, expires = ?4, media_id = 0
    WHERE volume = ?5 AND path = ?3 AND origin IS NULL AND size IS ?6''';

  // The row that was at this place before is only a memory of a missing photo.
  static const _followOutOfBin = '''
    UPDATE OR REPLACE photo SET path = ?1, folder = ?2, origin = NULL, expires = NULL
    WHERE volume = ?3 AND origin = ?1 AND media_id = ?4''';

  static String _keyOf(String volume, String path) => '$volume:$path'.toLowerCase();

  static String _folderOf(String path) {
    final folder = p.posix.dirname(path);
    return folder == '.' ? '' : folder;
  }

  static List<Object?> _values(MediaRow row, int run, BinnedFile? file) {
    return [
      row.mediaId,
      row.volume,
      row.path,
      _folderOf(row.path),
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
      file?.origin,
      // Not every phone says it.
      row.expires ?? file?.expires,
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
    while (!_mustStop) {
      final (modified, id) = after ?? (1 << 62, 0);
      final rows = await _db.getAll(
        'SELECT id, volume, path, kind, index_taken, modified, known, taken_entered, motion, $metadataColumns FROM photo '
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
      final motions = <List<Object?>>[];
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
          final hasClip = next.current.hasClip ? 1 : 0;
          if (hasClip != row['motion']) motions.add([hasClip, row['id']]);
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
      await _db.writeTransaction((tx) async {
        await saveMetadata(tx, updates);
        await tx.executeBatch('UPDATE photo SET motion = ? WHERE id = ?', motions);
      });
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
