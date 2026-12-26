import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/filter_condition.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/data/metadata_rows.dart';
import 'package:simplyphoto/platform/folder_files.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:simplyphoto/platform/text_file.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// Writes the metadata of a file. Replaced in tests.
typedef MetadataFileWriter = Future<WriteResult> Function(String path, MetadataChange change, PhotoMetadata known);

/// Formats whose files hold their metadata (EDT-12).
const _writableTypes = {'image/jpeg', 'image/jpg', 'image/png', 'image/webp'};

/// [PhotoRepository] on top of the local library and the system media index.
class LibraryRepository implements PhotoRepository {
  /// Creates the repository.
  LibraryRepository({
    required this._db,
    required this._index,
    required this._updater,
    this._readCameraData = readCameraDataFile,
    this._writeFile = writeMetadataFile,
    this._checkFiles = checkWritableFiles,
  }) {
    _updates = _updater.changes.listen(_changes.add);
  }

  static final _log = Logger('LibraryRepository');

  final SqliteDatabase _db;
  final MediaIndex _index;
  final LibraryUpdater _updater;
  final Future<CameraData> Function(String path) _readCameraData;
  final MetadataFileWriter _writeFile;
  final Future<Map<int, FailureReason>> Function(List<String> paths) _checkFiles;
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
    final (shown, hidden) = await _shown();
    final (where, chosen) = await _condition(source);
    final parameters = [...hidden, ...chosen];
    final sql =
        'SELECT id, kind, modified, duration FROM photo WHERE $shown AND $where '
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

  Future<Condition> _condition(PhotoSource source) async {
    switch (source) {
      case FilteredPhotos(:final filter):
        return _filterCondition(filter);
      case AlbumPhotos(album: SavedAlbumId(:final key)):
        throw ArgumentError.value(key, 'source', 'a saved album is shown by its filter');
      case CameraPhotos():
        return inFolders((await _allFolders()).where(_options.isInCameraTab));
      case AlbumPhotos(album: FixedAlbumId(:final album)):
        final where = switch (album) {
          FixedAlbum.favourites => isFavouriteRow,
          FixedAlbum.tagged => isTaggedRow,
          FixedAlbum.allPhotos => 'kind = ${PhotoKind.image.index}',
          FixedAlbum.allVideos => 'kind = ${PhotoKind.video.index}',
          FixedAlbum.everything => '1',
        };
        return (where, const <Object?>[]);
      case AlbumPhotos(album: MessengerAlbumId(:final messenger)):
        return inFolders((await _allFolders()).where((folder) => messengerOf(folder.path) == messenger));
      case AlbumPhotos(album: FolderAlbumId(:final folder)):
        return inFolders([folder]);
    }
  }

  Future<Condition> _filterCondition(PhotoFilter filter) async {
    final (where, parameters) = filterCondition(filter);
    final conditions = [(where, parameters)];
    var place = filter.place;
    if (filter.album case final album?) {
      conditions.add(await _condition(AlbumPhotos(album)));
      place = '';
    } else if (place.trim().isNotEmpty) {
      final named = foldersNamed(place, await _allFolders());
      if (named.isNotEmpty) {
        conditions.add(inFolders(named));
        place = '';
      }
    }
    if (place.trim().isNotEmpty || filter.words.trim().isNotEmpty) {
      final ids = await _db.readLock((tx) => tx.computeWithDatabase(idsWithText(place: place, words: filter.words)));
      conditions.add(('id IN (SELECT value FROM json_each(?))', [jsonEncode(ids)]));
    }
    return (
      conditions.map((condition) => condition.$1).join(' AND '),
      [for (final (_, values) in conditions) ...values],
    );
  }

  /// The condition for photos that are there and that the user wants to see (VID-7, COL-13).
  Future<Condition> _shown() async {
    final shown = _options.showVideos
        ? 'missing_since IS NULL'
        : 'missing_since IS NULL AND kind != ${PhotoKind.video.index}';
    if (!_options.hidesAlbums) return (shown, const <Object?>[]);
    final (hidden, parameters) = inFolders((await _allFolders()).where(_options.isHidden));
    return ('$shown AND NOT $hidden', parameters);
  }

  @override
  Future<int> countOf(PhotoFilter filter) async {
    final (shown, hidden) = await _shown();
    final (where, chosen) = await _condition(FilteredPhotos(filter));
    final row = await _db.get('SELECT count(*) AS count FROM photo WHERE $shown AND $where', [...hidden, ...chosen]);
    return row['count'] as int;
  }

  @override
  Future<List<SearchWord>> searchWords() async {
    final (shown, parameters) = await _shown();
    final sql =
        'SELECT folder, path, CASE WHEN marks > 0 THEN '
        '(SELECT group_concat(tag, char(31)) FROM photo_tag WHERE photo_id = photo.id) END '
        'FROM photo WHERE $shown';
    return _db.readLock((tx) => tx.computeWithDatabase(_collectWords(sql, parameters)));
  }

  static Future<List<SearchWord>> Function(CommonDatabase) _collectWords(String sql, List<Object?> parameters) =>
      (db) async {
        final collector = WordCollector();
        for (final row in db.select(sql, parameters).rows) {
          collector.add(
            folder: row[0]! as String,
            name: p.posix.basename(row[1]! as String),
            tags: (row[2] as String?)?.split('\u001F') ?? const [],
          );
        }
        return collector.words;
      };

  @override
  Future<Map<DateTime, int>> days({required bool byTaken}) async {
    final (shown, parameters) = await _shown();
    final (day, known) = byTaken
        ? ("date(taken / 1000.0, 'unixepoch')", 'taken IS NOT NULL')
        : ("date(modified, 'unixepoch', 'localtime')", 'modified > 0');
    final rows = await _db.getAll(
      'SELECT $day AS day, count(*) AS count FROM photo WHERE $shown AND $known GROUP BY day ORDER BY day',
      parameters,
    );
    return {for (final row in rows) ?parseDay(row['day'] as String? ?? ''): row['count'] as int};
  }

  @override
  Future<List<(SavedAlbum, PhotoGroup)>> savedAlbums() async {
    final (files, roots) = await (_index.filesNamed(savedAlbumExtension), _index.volumes()).wait;
    final (shown, hidden) = await _shown();
    final albums = <(SavedAlbum, PhotoGroup)>[];
    for (final (:volume, :path, :modified) in files) {
      final String? text;
      try {
        text = await DiskTextFile(p.posix.join(roots[volume] ?? '', path)).read();
        if (text == null) continue;
        final (filter, order) = decodeSavedAlbum(text);
        final (where, chosen) = await _condition(FilteredPhotos(filter));
        final groups = await _groups('$shown AND $where', [...hidden, ...chosen], by: const []);
        albums.add((
          SavedAlbum(
            id: SavedAlbumId(volume: volume, path: path),
            filter: filter,
            order: order,
            created: modified * 1000,
          ),
          groups.firstOrNull?.$2 ?? PhotoGroup.empty,
        ));
      } on FormatException catch (e) {
        _log.warning('An album file is damaged or of a newer version: ${e.message}');
      } on FileSystemException catch (e, s) {
        _log.warning('An album file could not be read: ${e.osError?.message ?? e.message}', e, s);
      }
    }
    return albums;
  }

  SavedAlbumId _savedAlbumIn(String volume, String folder, String name) {
    final file = '${name.trim()}$savedAlbumExtension';
    if (!isAllowedFolderName(name.trim()) || !isAllowedFolderName(file)) {
      throw const FolderException(FolderProblem.name);
    }
    return SavedAlbumId(volume: volume, path: folder.isEmpty ? file : '$folder/$file');
  }

  Future<String> _fileOf(SavedAlbumId album) => _pathOf(PhotoFolder(volume: album.volume, path: album.path, count: 0));

  @override
  Future<bool> hasSavedAlbum(PhotoFolder folder, String name) =>
      _change(() async => isTaken(await _fileOf(_savedAlbumIn(folder.volume, folder.path, name))));

  @override
  Future<SavedAlbumId> saveAlbum(PhotoFolder folder, String name, PhotoFilter filter, SortOrder order) =>
      _change(() async {
        final album = _savedAlbumIn(folder.volume, folder.path, name);
        final path = await _fileOf(album);
        await DiskTextFile(path).write(encodeSavedAlbum(filter, order));
        await _scan(changed: [path]);
        _changes.add(null);
        return album;
      });

  @override
  Future<SavedAlbumId> renameSavedAlbum(SavedAlbumId album, String name) => _change(() async {
    final folder = p.posix.dirname(album.path);
    final renamed = _savedAlbumIn(album.volume, folder == '.' ? '' : folder, name);
    if (renamed.path == album.path) return album;
    final (from, to) = (await _fileOf(album), await _fileOf(renamed));
    if (renamed.key != album.key && await isTaken(to)) throw const FolderException(FolderProblem.exists);
    await renameFile(from, to);
    await _scan(changed: [to], gone: [from]);
    _changes.add(null);
    return renamed;
  });

  @override
  Future<void> deleteSavedAlbum(SavedAlbumId album) => _change(() async {
    final path = await _fileOf(album);
    await deleteFile(path);
    await _scan(gone: [path]);
    _changes.add(null);
  });

  /// All folders with photos, the hidden ones too.
  Future<List<PhotoFolder>> _allFolders() => _readFolders('missing_since IS NULL', const []);

  Future<List<PhotoFolder>> _readFolders(String where, List<Object?> parameters) async {
    final rows = await _db.getAll(
      'SELECT volume, folder, count(*) AS count FROM photo WHERE $where GROUP BY volume, folder '
      'ORDER BY count DESC, volume, folder',
      parameters,
    );
    return [
      for (final row in rows)
        PhotoFolder(volume: row['volume'] as String, path: row['folder'] as String, count: row['count'] as int),
    ];
  }

  @override
  Future<List<PhotoFolder>> folders() async {
    final (shown, parameters) = await _shown();
    return _readFolders(shown, parameters);
  }

  @override
  Future<List<PhotoFolder>> hiddenFolders() async => (await _allFolders()).where(_options.isHidden).toList();

  /// Counts the photos of each group and finds their newest ones. [by] are the columns that make a group.
  Future<List<(Map<String, dynamic>, PhotoGroup)>> _groups(
    String where,
    List<Object?> parameters, {
    required List<String> by,
  }) async {
    final partition = [...by, 'kind'].join(', ');
    // A photo without a date counts with the date of its file.
    final rows = await _db.getAll('''
      SELECT * FROM (
        SELECT id, volume, folder, kind, modified, duration, coalesce(taken, modified * 1000) AS time,
          row_number() OVER newest AS place,
          count(*) OVER whole AS count, coalesce(sum(size) OVER whole, 0) AS bytes
        FROM photo WHERE $where
        WINDOW whole AS (PARTITION BY $partition),
          newest AS (PARTITION BY $partition ORDER BY coalesce(taken, modified * 1000) DESC, id DESC)
      ) WHERE place <= $coverSize ORDER BY $partition, place''', parameters);
    // Upper and lower case count as the same, as in the grouping.
    List<String> group(Map<String, dynamic> row) => [for (final column in by) (row[column] as String).toLowerCase()];
    final groups = <(Map<String, dynamic>, PhotoGroup)>[];
    for (var i = 0; i < rows.length;) {
      final first = rows[i];
      final names = group(first);
      final counts = [0, 0];
      var bytes = 0;
      final cover = <CoverPhoto>[];
      for (; i < rows.length; i++) {
        final row = rows[i];
        if (group(row).indexed.any((name) => name.$2 != names[name.$1])) break;
        final kind = row['kind'] as int;
        if (row['place'] == 1) {
          counts[kind] = row['count'] as int;
          bytes += row['bytes'] as int;
        }
        final duration = row['duration'] as int? ?? 0;
        cover.add(
          CoverPhoto(
            PhotoEntry(
              id: PhotoId(row['id'] as int),
              kind: PhotoKind.values[kind],
              modified: row['modified'] as int,
              duration: duration == 0 ? null : Duration(milliseconds: duration),
            ),
            row['time'] as int,
          ),
        );
      }
      final [images, videos] = counts;
      groups.add((first, PhotoGroup(images: images, videos: videos, bytes: bytes, cover: cover)));
    }
    return groups;
  }

  @override
  Future<List<FolderContent>> folderContents() async {
    final (shown, parameters) = await _shown();
    return [
      for (final (row, PhotoGroup(:images, :videos, :bytes, :cover)) in await _groups(
        shown,
        parameters,
        by: const ['volume', 'folder'],
      ))
        FolderContent(
          folder: PhotoFolder(volume: row['volume'] as String, path: row['folder'] as String, count: images + videos),
          images: images,
          videos: videos,
          bytes: bytes,
          cover: cover,
        ),
    ];
  }

  @override
  Future<({PhotoGroup favourites, PhotoGroup tagged})> tagContents() async {
    final (shown, parameters) = await _shown();
    Future<PhotoGroup> group(String where) async =>
        (await _groups('$shown AND $where', parameters, by: const [])).firstOrNull?.$2 ?? PhotoGroup.empty;
    return (favourites: await group(isFavouriteRow), tagged: await group(isTaggedRow));
  }

  @override
  Future<Map<PhotoId, PhotoMarks>> marks() async => {
    for (final row in await _db.getAll('SELECT id, marks FROM photo WHERE marks > 0'))
      PhotoId(row['id'] as int): marksOf(row['marks'] as int),
  };

  static String _idList(List<PhotoId> ids) => jsonEncode([for (final id in ids) id.value]);

  @override
  Future<Map<String, int>> tagCounts({List<PhotoId>? ids}) async {
    final (shown, parameters) = await _shown();
    final rows = await _db.getAll(
      'SELECT min(tag) AS tag, count(*) AS count FROM photo_tag JOIN photo ON photo.id = photo_id '
      'WHERE ${ids == null ? shown : 'photo_id IN (SELECT value FROM json_each(?))'} '
      'GROUP BY tag ORDER BY tag',
      ids == null ? parameters : [_idList(ids)],
    );
    return {for (final row in rows) row['tag'] as String: row['count'] as int};
  }

  @override
  Future<List<PhotoId>> photosWithTag(String tag) async {
    final (shown, parameters) = await _shown();
    final rows = await _db.getAll(
      'SELECT id FROM photo WHERE $shown AND id IN (SELECT photo_id FROM photo_tag WHERE tag = ?) ORDER BY id',
      [...parameters, tag],
    );
    return [for (final row in rows) PhotoId(row['id'] as int)];
  }

  Future<Map<int, Map<String, dynamic>>> _rowsOf(List<PhotoId> ids) async => {
    for (final row in await _db.getAll(
      'SELECT id, volume, path, mime_type, known, taken_entered, $metadataColumns FROM photo '
      'WHERE missing_since IS NULL AND id IN (SELECT value FROM json_each(?))',
      [_idList(ids)],
    ))
      row['id'] as int: row,
  };

  static bool _holdsMetadata(Map<String, dynamic> row) => _writableTypes.contains(row['mime_type']);

  @override
  Future<int> libraryOnlyCount(List<PhotoId> ids) async =>
      (await _rowsOf(ids)).values.where((row) => !_holdsMetadata(row)).length;

  @override
  Future<List<PhotoFailure>> checkWritable(List<PhotoId> ids) async {
    final (rows, roots) = await (_rowsOf(ids), _index.volumes()).wait;
    final files = [
      for (final row in rows.values)
        if (_holdsMetadata(row)) row,
    ];
    final paths = [for (final row in files) p.posix.join(roots[row['volume']] ?? '', row['path'] as String)];
    return [
      for (final MapEntry(key: index, value: reason) in (await _checkFiles(paths)).entries)
        PhotoFailure(files[index]['path'] as String, reason),
    ];
  }

  @override
  Future<ChangeReport> changeMetadata(
    List<PhotoId> ids,
    MetadataChange change, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _updater.exclusive(() async {
    final (rows, roots) = await (_rowsOf(ids), _index.volumes()).wait;
    final failures = <PhotoFailure>[];
    final rewritten = <String>[];
    var (done, libraryOnly) = (0, 0);
    for (final (i, id) in ids.indexed) {
      if (isCancelled?.call() ?? false) break;
      final row = rows[id.value];
      final root = roots[row?['volume']];
      if (row == null || root == null) {
        failures.add(PhotoFailure(row?['path'] as String? ?? '', FailureReason.missing));
      } else {
        final path = p.posix.join(root, row['path'] as String);
        // Before the first reading the date is only the one of the media index.
        final isKnown = row['known'] == 1 || !_holdsMetadata(row);
        final known = isKnown ? metadataOf(row) : const PhotoMetadata();
        final result = _holdsMetadata(row) ? await _writeFile(path, change, known) : const MetadataUnsupported();
        switch (result) {
          case MetadataWritten(:final metadata, :final size, :final isRewritten):
            await _db.writeTransaction((tx) async {
              await saveMetadata(tx, [(id.value, metadata)]);
              await tx.execute('UPDATE photo SET size = ? WHERE id = ?', [size, id.value]);
            });
            if (isRewritten) rewritten.add(path);
            done++;
          case MetadataUnsupported():
            await _db.writeTransaction((tx) async {
              await saveMetadata(tx, [(id.value, change.applyTo(known))]);
              if (change.date != null) {
                await tx.execute('UPDATE photo SET taken_entered = 1 WHERE id = ?', [id.value]);
              }
            });
            done++;
            libraryOnly++;
          case MetadataNotWritten(:final reason, :final details):
            _log.warning('The metadata of a photo could not be written: $details');
            failures.add(PhotoFailure(row['path'] as String, reason));
        }
      }
      onProgress?.call(i + 1);
    }
    if (rewritten.isNotEmpty) await _scan(changed: rewritten);
    if (done > 0) _changes.add(null);
    return ChangeReport(done: done, total: ids.length, failures: failures, libraryOnly: libraryOnly);
  });

  @override
  Future<bool> isShown(String uri) async {
    final mediaId = int.tryParse(p.posix.basename(uri));
    final (shown, parameters) = await _shown();
    return await _db.getOptional('SELECT 1 FROM photo WHERE $shown AND media_id = ?', [...parameters, mediaId]) != null;
  }

  Future<String> _pathOf(PhotoFolder folder) async {
    final root = (await _index.volumes())[folder.volume];
    if (root == null) throw const FolderException(FolderProblem.failed, 'The storage is not there');
    return p.posix.join(root, folder.path);
  }

  /// Runs a command on folders. Whatever the system refuses becomes a [FolderException].
  Future<T> _change<T>(Future<T> Function() work) => _updater.exclusive(() async {
    try {
      return await work();
    } on FileSystemException catch (e, s) {
      _log.warning('A folder could not be changed', e.osError?.message ?? e.message, s);
      throw FolderException(FolderProblem.failed, e.osError?.message ?? e.message);
    }
  });

  /// The change is made already. The system finds it sooner or later by itself too.
  Future<void> _scan({List<String> changed = const [], List<String> gone = const []}) async {
    try {
      await _index.scan(changed: changed, gone: gone);
    } on PlatformException catch (e, s) {
      _log.warning('The system did not read a folder again: ${e.code}', e, s);
    }
  }

  @override
  Future<bool> folderExists(PhotoFolder folder) async {
    final root = (await _index.volumes())[folder.volume];
    return root != null && await isFolder(p.posix.join(root, folder.path));
  }

  @override
  Future<PhotoFolder> createFolder(String name) => _change(() async {
    if (!isAllowedFolderName(name)) throw const FolderException(FolderProblem.name);
    final folder = PhotoFolder(volume: 'primary', path: 'Pictures/$name', count: 0);
    final path = await _pathOf(folder);
    if (await isTaken(path)) throw const FolderException(FolderProblem.exists);
    await createFolderAt(path);
    return folder;
  });

  @override
  Future<PhotoFolder> renameFolder(PhotoFolder folder, String text) => _change(() async {
    final to = PhotoFolder(volume: folder.volume, path: renamedPath(folder, text), count: folder.count);
    if (to.path == folder.path) return to;
    final (oldPath, newPath) = (await _pathOf(folder), await _pathOf(to));
    // Another case of the same name is the same folder.
    if (to.key != folder.key && await isTaken(newPath)) throw const FolderException(FolderProblem.exists);
    await moveFolder(oldPath, newPath);
    try {
      await _db.writeTransaction((tx) async {
        final parameters = [to.path, folder.path, folder.volume, folder.path];
        // The rows keep their ids, and with them all that is known only here (LIB-17). What was at the new place
        // before is gone, as no folder was there.
        await tx.execute('''
          UPDATE OR REPLACE photo SET path = ?1 || substr(path, length(?2) + 1),
            folder = ?1 || substr(folder, length(?2) + 1)
          WHERE volume = ?3 AND (folder = ?4 OR substr(folder, 1, length(?4) + 1) = ?4 || '/' COLLATE NOCASE)
          ''', parameters);
      });
    } on Object {
      await moveFolder(newPath, oldPath);
      rethrow;
    }
    await _scan(changed: [newPath], gone: [oldPath]);
    _changes.add(null);
    return to;
  });

  @override
  Future<bool> removeEmptyFolder(PhotoFolder folder) => _change(() async {
    final path = await _pathOf(folder);
    final isRemoved = await removeIfEmpty(path);
    if (isRemoved) await _scan(gone: [path]);
    return isRemoved;
  });

  @override
  Future<void> setHiddenFromAllApps(PhotoFolder folder, {required bool isHidden}) => _change(() async {
    final path = await _pathOf(folder);
    if (!isHidden && !await isFolder(path)) return;
    await setNoMedia(path, isHidden: isHidden);
    await _scan(changed: [path], gone: [if (!isHidden) p.posix.join(path, noMediaName)]);
    // In some folders the system deletes the file again. Which ones may depend on the phone (docs/hiding.md).
    if (isHidden && !await isTaken(p.posix.join(path, noMediaName))) {
      throw const FolderException(FolderProblem.failed, 'The system removed the file');
    }
  });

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
    final row = await _db.getOptional(
      'SELECT id, volume, path, kind, size, width, height, modified, media_id, $metadataColumns '
      'FROM photo WHERE id = ?',
      [id.value],
    );
    if (row == null) return null;
    final metadata = metadataOf(row);
    final (volume, path) = (row['volume'] as String, row['path'] as String);
    final isVideo = row['kind'] == PhotoKind.video.index;
    int? positive(String column) => switch (row[column]) {
      final int value when value > 0 => value,
      _ => null,
    };
    final modified = positive('modified');
    return PhotoDetails(
      folder: p.posix.dirname(path) == '.' ? '' : p.posix.dirname(path),
      name: p.posix.basename(path),
      size: row['size'] as int?,
      width: positive('width'),
      height: positive('height'),
      taken: metadata.taken,
      modified: modified == null ? null : DateTime.fromMillisecondsSinceEpoch(modified * 1000),
      latitude: metadata.latitude,
      longitude: metadata.longitude,
      title: metadata.title,
      description: metadata.description,
      tags: metadata.tags ?? const [],
      rating: metadata.rating,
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
