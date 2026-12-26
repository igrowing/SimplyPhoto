import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// [PhotoRepository] on top of the local library and the system media index.
class LibraryRepository implements PhotoRepository {
  /// Creates the repository.
  LibraryRepository({
    required this._db,
    required this._index,
    required this._updater,
    this._readCameraData = readCameraDataFile,
  }) {
    _updates = _updater.changes.listen(_changes.add);
  }

  static final _log = Logger('LibraryRepository');

  final SqliteDatabase _db;
  final MediaIndex _index;
  final LibraryUpdater _updater;
  final Future<CameraData> Function(String path) _readCameraData;
  final _changes = StreamController<void>.broadcast();
  late final StreamSubscription<void> _updates;
  LibraryOptions _options = const LibraryOptions();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  LibraryOptions get options => _options;

  @override
  set options(LibraryOptions value) {
    if (value == _options) return;
    _options = value;
    _changes.add(null);
  }

  /// Stops following the updater.
  Future<void> dispose() async {
    await _updates.cancel();
    await _changes.close();
  }

  @override
  bool get isReading => _updater.isReading;

  @override
  Future<PhotoList> photos(PhotoSource source, SortOrder order) async {
    final (where, parameters) = await _condition(source);
    final sql =
        'SELECT id, kind, modified, duration FROM photo WHERE $_shown AND $where '
        'ORDER BY ${_orderBy(order)}';
    // Packed on the database's isolate, so that a large collection does not hold up the UI.
    final columns = await _db.readLock((tx) => tx.computeWithDatabase(_pack(sql, parameters)));
    return PhotoList(ids: columns.$1, kinds: columns.$2, modified: columns.$3, durations: columns.$4);
  }

  static Future<(Int64List, Uint8List, Int64List, Int64List)> Function(CommonDatabase) _pack(
    String sql,
    List<Object?> parameters,
  ) => (db) async {
    final rows = db.select(sql, parameters).rows;
    int number(List<Object?> row, int column) => row[column] as int? ?? 0;
    return (
      Int64List.fromList([for (final row in rows) number(row, 0)]),
      Uint8List.fromList([for (final row in rows) number(row, 1)]),
      Int64List.fromList([for (final row in rows) number(row, 2)]),
      Int64List.fromList([for (final row in rows) number(row, 3)]),
    );
  };

  Future<(String, List<Object?>)> _condition(PhotoSource source) async {
    switch (source) {
      case CameraPhotos():
        final chosen = (await folders()).where(_options.isInCameraTab).toList();
        if (chosen.isEmpty) return ('0', const <Object?>[]);
        return (
          '(volume, folder) IN (VALUES ${List.filled(chosen.length, '(?, ?)').join(', ')})',
          [
            for (final folder in chosen) ...[folder.volume, folder.path],
          ],
        );
    }
  }

  /// Photos that are there and that the user wants to see (VID-7).
  String get _shown =>
      _options.showVideos ? 'missing_since IS NULL' : 'missing_since IS NULL AND kind != ${PhotoKind.video.index}';

  @override
  Future<List<PhotoFolder>> folders() async {
    final rows = await _db.getAll(
      'SELECT volume, folder, count(*) AS count FROM photo WHERE $_shown GROUP BY volume, folder '
      'ORDER BY count DESC, volume, folder',
    );
    return [
      for (final row in rows)
        PhotoFolder(volume: row['volume'] as String, path: row['folder'] as String, count: row['count'] as int),
    ];
  }

  @override
  Future<void> rebuild() => _updater.rebuild();

  /// Photos without a value come last in both directions.
  static String _orderBy(SortOrder order) {
    final direction = order.descending ? 'DESC' : 'ASC';
    return switch (order.field) {
      SortField.date => 'taken IS NULL, taken $direction, id $direction',
      SortField.name => 'volume, path $direction',
      SortField.place => 'latitude IS NULL, latitude $direction, longitude $direction, id $direction',
      SortField.rating => 'coalesce(rating, 0) $direction, taken IS NULL, taken $direction, id $direction',
      SortField.modified => 'modified = 0, modified $direction, id $direction',
      SortField.width => 'coalesce(max(width, height), 0) = 0, max(width, height) $direction, id $direction',
      SortField.size => 'size IS NULL, size $direction, id $direction',
    };
  }

  @override
  Future<SortValue?> sortValue(PhotoId id, SortField field) async {
    final row = await _db.getOptional('SELECT * FROM photo WHERE id = ?', [id.value]);
    if (row == null) return null;
    switch (field) {
      case SortField.date:
        final taken = row['taken'] as int?;
        return taken == null ? null : DayValue(DateTime.fromMillisecondsSinceEpoch(taken, isUtc: true));
      case SortField.modified:
        final modified = row['modified'] as int;
        return modified == 0 ? null : DayValue(DateTime.fromMillisecondsSinceEpoch(modified * 1000));
      case SortField.name:
        final path = row['path'] as String;
        return NameValue(p.posix.split(path).reversed.take(2).toList().reversed.join('/'));
      case SortField.place:
        final (latitude, longitude) = (row['latitude'] as double?, row['longitude'] as double?);
        return latitude == null || longitude == null ? null : PlaceValue(latitude, longitude);
      case SortField.rating:
        return RatingValue(row['rating'] as int? ?? 0);
      case SortField.width:
        final (width, height) = (row['width'] as int? ?? 0, row['height'] as int? ?? 0);
        return width == 0 && height == 0 ? null : WidthValue(width > height ? width : height);
      case SortField.size:
        final size = row['size'] as int?;
        return size == null ? null : SizeValue(size);
    }
  }

  @override
  Future<Uint8List> preview(PhotoId id, int size) async {
    final row = await _db.getOptional('SELECT media_id, kind FROM photo WHERE id = ?', [id.value]);
    if (row == null) throw const PhotoUnavailable('not in the library');
    try {
      return await _index.preview(row['media_id'] as int, isVideo: row['kind'] == PhotoKind.video.index, size: size);
    } on PlatformException catch (e) {
      // The file may be gone without a word from the system (LIB-9).
      unawaited(_updater.update());
      throw PhotoUnavailable(e.code);
    }
  }

  @override
  Future<PhotoAddress> address(PhotoId id) async {
    final row = await _db.getOptional('SELECT media_id, kind, mime_type FROM photo WHERE id = ?', [id.value]);
    if (row == null) throw const PhotoUnavailable('not in the library');
    final isVideo = row['kind'] == PhotoKind.video.index;
    return PhotoAddress(
      uri: _index.uriOf(row['media_id'] as int, isVideo: isVideo),
      mimeType: row['mime_type'] as String? ?? (isVideo ? 'video/*' : 'image/*'),
    );
  }

  Future<T> _open<T>(PhotoId id, Future<T> Function(PhotoAddress address) read) async {
    final found = await address(id);
    try {
      return await read(found);
    } on PlatformException catch (e) {
      throw PhotoUnavailable(e.code);
    }
  }

  @override
  Future<Uint8List> screenImage(PhotoId id, {required int maxWidth, required int maxHeight}) =>
      _open(id, (photo) => _index.screenImage(photo.uri, maxWidth: maxWidth, maxHeight: maxHeight));

  @override
  Future<Uint8List?> imagePart(PhotoId id, PhotoPart part, {required int maxPixels}) =>
      _open(id, (photo) => _index.imagePart(photo.uri, part, maxPixels: maxPixels));

  @override
  Future<Uint8List?> animation(PhotoId id) => _open(
    id,
    (photo) async =>
        const {'image/gif', 'image/webp'}.contains(photo.mimeType) ? await _index.animation(photo.uri) : null,
  );

  @override
  Future<PhotoDetails?> details(PhotoId id) async {
    final row = await _db.getOptional('SELECT * FROM photo WHERE id = ?', [id.value]);
    if (row == null) return null;
    final (volume, path) = (row['volume'] as String, row['path'] as String);
    final isVideo = row['kind'] == PhotoKind.video.index;
    int? positive(String column) => switch (row[column]) {
      final int value when value > 0 => value,
      _ => null,
    };
    final (taken, modified) = (row['taken'] as int?, positive('modified'));
    return PhotoDetails(
      folder: p.posix.dirname(path) == '.' ? '' : p.posix.dirname(path),
      name: p.posix.basename(path),
      size: row['size'] as int?,
      width: positive('width'),
      height: positive('height'),
      taken: taken == null ? null : DateTime.fromMillisecondsSinceEpoch(taken, isUtc: true),
      modified: modified == null ? null : DateTime.fromMillisecondsSinceEpoch(modified * 1000),
      latitude: row['latitude'] as double?,
      longitude: row['longitude'] as double?,
      camera: isVideo ? const CameraData() : await _cameraData(volume, path),
      video: isVideo ? await _videoData(row['media_id'] as int) : null,
    );
  }

  /// If the file cannot be read, the rest of the details is still shown.
  Future<CameraData> _cameraData(String volume, String path) async {
    final root = (await _index.volumes())[volume];
    if (root == null) return const CameraData();
    try {
      return await _readCameraData(p.posix.join(root, path));
    } on FormatException catch (e) {
      _log.info('A photo has damaged metadata: ${e.message}');
    } on FileSystemException catch (e) {
      _log.warning('A photo could not be opened: ${e.osError?.message ?? e.message}');
    }
    return const CameraData();
  }

  Future<VideoData?> _videoData(int mediaId) async {
    try {
      return await _index.videoData(_index.uriOf(mediaId, isVideo: true));
    } on PlatformException catch (e) {
      _log.warning('The values of a video could not be read: ${e.code}');
      return null;
    }
  }
}

/// [SettingsStore] in the library's database.
class DatabaseSettingsStore implements SettingsStore {
  /// Creates the store.
  const DatabaseSettingsStore(this._db);

  final SqliteDatabase _db;

  @override
  Future<String?> read(String key) async {
    final row = await _db.getOptional('SELECT value FROM setting WHERE key = ?', [key]);
    return row?['value'] as String?;
  }

  @override
  Future<void> write(String key, String value) async {
    await _db.execute('INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)', [key, value]);
  }
}
