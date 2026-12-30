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
import 'package:simplyphoto/data/people_store.dart';
import 'package:simplyphoto/data/photo_transfers.dart';
import 'package:simplyphoto/platform/folder_files.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:simplyphoto/platform/photo_files.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:simplyphoto/platform/text_file.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// Writes the metadata of a file. Replaced in tests.
typedef MetadataFileWriter = Future<WriteResult> Function(String path, MetadataChange change, PhotoMetadata known);

/// Formats whose files hold their metadata (EDT-12).
const _writableTypes = {'image/jpeg', 'image/jpg', 'image/png', 'image/webp'};

/// Condition for photos that are there and not in the recycle bin.
const _isPresent = 'missing_since IS NULL AND origin IS NULL';

/// Condition for photos in the recycle bin.
const _isBinned = 'missing_since IS NULL AND origin IS NOT NULL';

/// [PhotoRepository] on top of the local library and the system media index.
class LibraryRepository implements PhotoRepository {
  /// Creates the repository.
  LibraryRepository({
    required this._db,
    required this._index,
    required this._updater,
    required this._recycleBin,
    this._places,
    this._readCameraData = readCameraDataFile,
    this._findClip = findMotionClipFile,
    this._writeFile = writeMetadataFile,
    this._checkFiles = checkWritableFiles,
    this._now = DateTime.now,
  }) {
    _updates = _updater.changes.listen(_changes.add);
    _renames = _places?.renamed.listen((_) {
      _townNames.clear();
      _changes.add(null);
    });
  }

  static final _log = Logger('LibraryRepository');

  final SqliteDatabase _db;
  final MediaIndex _index;
  final LibraryUpdater _updater;
  final RecycleBin _recycleBin;
  final PlaceFinder? _places;
  final DateTime Function() _now;
  late final _transfers = PhotoTransfers(_db, _recycleBin);
  final Future<CameraData> Function(String path) _readCameraData;
  final Future<MotionClip?> Function(String path) _findClip;
  final MetadataFileWriter _writeFile;
  final Future<Map<int, FailureReason>> Function(List<String> paths) _checkFiles;
  final _changes = StreamController<void>.broadcast();
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<void>? _renames;
  final _townNames = <int, PlaceNames>{};

  /// As many as `MediaChannel.kt` has threads for them. What waits there cannot be put in order any more.
  final _previews = PreviewQueue(parallel: 4);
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

  @override
  late final PeopleStore people = PeopleStore(
    _db,
    shown: _shown,
    onChanged: ({required isUrgent}) => isUrgent ? _changes.add(null) : _changeSoon(),
  );

  /// Stops following the updater.
  Future<void> dispose() async {
    _labelTimer?.cancel();
    await _updates.cancel();
    await _renames?.cancel();
    await _changes.close();
  }

  @override
  bool get isReading => _updater.isReading;

  @override
  bool get isFilling => _updater.isFilling;

  @override
  Future<PhotoList> photos(PhotoSource source, SortOrder order) async {
    if (source case ChosenPhotos(ids: [final id]) when PhotoId(id).isForeign) return _foreignList(id);
    final isBin = source.isRecycleBin;
    final (shown, hidden) = isBin ? (_isBinned, const <Object?>[]) : await _shown();
    final (where, chosen) = isBin ? ('1', const <Object?>[]) : await _condition(source);
    final parameters = [...hidden, ...chosen];
    final sql =
        'SELECT id, kind, modified, duration, motion FROM photo WHERE $shown AND $where '
        // The last deleted photo comes first (ALB-8).
        'ORDER BY ${isBin ? 'expires DESC, id DESC' : _orderBy(order)}';
    // Packed on the database's isolate, so that a large collection does not hold up the UI.
    final columns = await _db.readLock((tx) => tx.computeWithDatabase(_pack(sql, parameters)));
    return PhotoList(
      ids: columns.$1,
      kinds: columns.$2,
      modified: columns.$3,
      durations: columns.$4,
      motions: columns.$5,
    );
  }

  static Future<(Int64List, Uint8List, Int64List, Int64List, Uint8List)> Function(CommonDatabase) _pack(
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
      Uint8List.fromList([for (final row in rows) number(row, 4)]),
    );
  };

  @override
  Future<PhotoPositions> positions(PhotoSource source) async {
    final (shown, hidden) = await _shown();
    final (where, chosen) = await _condition(source);
    final sql =
        'SELECT id, latitude, longitude FROM photo WHERE $shown AND $where AND latitude IS NOT NULL ORDER BY id';
    final columns = await _db.readLock((tx) => tx.computeWithDatabase(_packPositions(sql, [...hidden, ...chosen])));
    return PhotoPositions(ids: columns.$1, latitudes: columns.$2, longitudes: columns.$3);
  }

  static Future<(Int64List, Float64List, Float64List)> Function(CommonDatabase) _packPositions(
    String sql,
    List<Object?> parameters,
  ) => (db) async {
    final rows = db.select(sql, parameters).rows;
    return (
      Int64List.fromList([for (final row in rows) row[0]! as int]),
      Float64List.fromList([for (final row in rows) row[1]! as double]),
      Float64List.fromList([for (final row in rows) row[2]! as double]),
    );
  };

  /// The names of [towns] in the language of the user.
  Future<Map<int, PlaceNames>> _namesOf(Iterable<int> towns) async {
    final missing = {
      for (final town in towns)
        if (town >= 0 && !_townNames.containsKey(town)) town,
    }.toList();
    final places = _places;
    if (places != null && missing.isNotEmpty) {
      _townNames.addAll(Map.fromIterables(missing, await places.namesOfTowns(missing)));
    }
    return _townNames;
  }

  Future<List<int>> _usedTowns() async => [
    for (final row in await _db.getAll('SELECT DISTINCT town FROM photo WHERE town >= 0')) row['town'] as int,
  ];

  /// What a search finds a town by: its names in the language of the user and in English (AUT-21).
  Future<Map<int, String>> _townTexts() async {
    final places = _places;
    final towns = await _usedTowns();
    if (places == null || towns.isEmpty) return const {};
    final (own, english) = await (_namesOf(towns), places.namesOfTowns(towns, isEnglish: true)).wait;
    return {
      for (final (i, town) in towns.indexed) town: [...?own[town]?.parts, ...english[i].parts].join('\n'),
    };
  }

  /// The address at a position, or the nearest one within [addressDistance] (AUT-24).
  Future<({int id, String text})?> _addressAt(double latitude, double longitude) async {
    ({int id, String text})? nearest;
    var distance = addressDistance;
    for (final row in await _rowsAround('address', latitude, longitude)) {
      final next = distanceBetween(latitude, longitude, row['latitude'] as double, row['longitude'] as double);
      if (next <= distance) (nearest, distance) = ((id: row['id'] as int, text: row['text'] as String), next);
    }
    return nearest;
  }

  /// The rows of [table] whose position is at most [addressDistance] away, and some more.
  Future<List<Map<String, dynamic>>> _rowsAround(String table, double latitude, double longitude) {
    final area = areaAround(latitude, longitude, addressDistance);
    final (west, east) = (area.west ?? -180, area.east ?? 180);
    return _db.getAll(
      'SELECT * FROM $table WHERE latitude BETWEEN ? AND ? '
      'AND ${west <= east ? 'longitude BETWEEN ? AND ?' : '(longitude >= ? OR longitude <= ?)'}',
      [area.south, area.north, west, east],
    );
  }

  @override
  Future<void> saveAddress(PhotoId id, String address) async {
    final row = await _db.getOptional('SELECT latitude, longitude FROM photo WHERE id = ?', [id.value]);
    // The position may have been taken away meanwhile.
    if ((row?['latitude'], row?['longitude']) case (final double latitude, final double longitude)) {
      final near = [
        for (final other in await _rowsAround('photo', latitude, longitude))
          if ((other['latitude'], other['longitude']) case (final double otherLatitude, final double otherLongitude)
              when other['id'] == id.value ||
                  other['address'] == null &&
                      distanceBetween(latitude, longitude, otherLatitude, otherLongitude) <= addressDistance)
            other['id'] as int,
      ];
      await _db.writeTransaction((tx) async {
        final added = await tx.execute(
          'INSERT INTO address (latitude, longitude, text) VALUES (?, ?, ?) RETURNING id',
          [latitude, longitude, address],
        );
        await tx.execute('UPDATE photo SET address = ? WHERE id IN (SELECT value FROM json_each(?))', [
          added.first['id'],
          jsonEncode(near),
        ]);
      });
      _changes.add(null);
    }
  }

  @override
  Future<bool> hasAddresses() async => await _db.getOptional('SELECT 1 FROM address LIMIT 1') != null;

  @override
  Future<void> deleteAddresses() async {
    await _db.writeTransaction((tx) async {
      await tx.execute('UPDATE photo SET address = NULL WHERE address IS NOT NULL');
      await tx.execute('DELETE FROM address');
    });
    _changes.add(null);
  }

  Future<Condition> _condition(PhotoSource source) async {
    switch (source) {
      case ChosenPhotos(:final ids):
        return ('id IN (SELECT value FROM json_each(?))', [jsonEncode(ids)]);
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
          // Filters never reach deleted photos (OPS-9).
          FixedAlbum.recycleBin => '0',
        };
        return (where, const <Object?>[]);
      case AlbumPhotos(album: PersonAlbumId(:final person)):
        return ('id IN (SELECT photo_id FROM face WHERE person = ?)', [person]);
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
      final (inAlbums, folders) = inFolders(named);
      switch (await people.photosOfName(place)) {
        // An album and a person may be called the same.
        case (final ofPersons, final persons)?:
          conditions.add(('($inAlbums OR $ofPersons)', [...folders, ...persons]));
          place = '';
        case null when named.isNotEmpty:
          conditions.add((inAlbums, folders));
          place = '';
        case null:
          break;
      }
    }
    if (place.trim().isNotEmpty || filter.words.trim().isNotEmpty) {
      final townNames = filter.words.trim().isEmpty ? const <int, String>{} : await _townTexts();
      final find = idsWithText(
        place: place,
        words: filter.words,
        townNames: townNames,
        personNames: await people.namesOfPersons('char(10)'),
        labelNames: {
          for (final MapEntry(key: label, value: own) in _labelTexts.own.entries)
            label: [...own, ...?_labelTexts.english[label]].join('\n'),
        },
      );
      final ids = await _db.readLock((tx) => tx.computeWithDatabase(find));
      conditions.add(('id IN (SELECT value FROM json_each(?))', [jsonEncode(ids)]));
    }
    return (
      conditions.map((condition) => condition.$1).join(' AND '),
      [for (final (_, values) in conditions) ...values],
    );
  }

  /// The condition for photos that are there and that the user wants to see (VID-7, COL-13).
  Future<Condition> _shown() async {
    final types = _options.mimeTypes;
    final shown = [
      _isPresent,
      if (!_options.showVideos) 'kind != ${PhotoKind.video.index}',
      if (types.isNotEmpty) '(${types.map((_) => 'lower(mime_type) GLOB ?').join(' OR ')})',
    ].join(' AND ');
    if (!_options.hidesAlbums) return (shown, types);
    final (hidden, parameters) = inFolders((await _allFolders()).where(_options.isHidden));
    return ('$shown AND NOT $hidden', [...types, ...parameters]);
  }

  /// Photos that only another app knows. Their ids are negative (VIE-23).
  final _foreign = <int, ({ForeignFile file, PhotoKind kind})>{};

  @override
  PhotoId openForeign(ForeignFile file, PhotoKind kind) {
    final id = -1 - _foreign.length;
    _foreign[id] = (file: file, kind: kind);
    return PhotoId(id);
  }

  PhotoList _foreignList(int id) {
    final kind = _foreign[id]?.kind;
    if (kind == null) return PhotoList.empty();
    return PhotoList.empty().withEntry(PhotoEntry(id: PhotoId(id), kind: kind, modified: 1, duration: null), at: 0);
  }

  @override
  Future<PhotoId?> find(ForeignFile file) async {
    if (file.path == null || file.isFolder) return null;
    final (shown, parameters) = await _shown();
    final row = await _db.getOptional('SELECT id FROM photo WHERE $shown AND volume = ? AND path = ?', [
      ...parameters,
      file.volume,
      file.path,
    ]);
    return row == null ? null : PhotoId(row['id'] as int);
  }

  @override
  Future<void> readFolder(PhotoFolder folder) async {
    final root = (await _index.volumes())[folder.volume];
    if (root == null) return;
    final known = {
      for (final row in await _db.getAll(
        'SELECT path FROM photo WHERE volume = ? AND folder = ? AND missing_since IS NULL',
        [folder.volume, folder.path],
      ))
        (row['path'] as String).toLowerCase(),
    };
    final path = p.posix.join(root, folder.path);
    await _scan(
      changed: [
        for (final name in await filesIn(path))
          if (kindOfFile(name) != null && !known.contains(p.posix.join(folder.path, name).toLowerCase()))
            p.posix.join(path, name),
      ],
    );
    await _updater.update();
  }

  /// The texts of the labels (AUT-5).
  LabelTexts get labelTexts => _labelTexts;
  LabelTexts _labelTexts = LabelTexts.none;
  set labelTexts(LabelTexts value) {
    _labelTexts = value;
    _changes.add(null);
  }

  static const _isImage = '$_isPresent AND kind = 0';
  static const _labelled = 9;
  static const _labelRefresh = Duration(seconds: 5);
  Timer? _labelTimer;

  @override
  Future<LabelProgress> labelProgress(Recognition wanted) async {
    final (waiting, parameters) = await _toRecognize(wanted);
    final row = await _db.get(
      'SELECT count(*) AS total, coalesce(sum(no_labels OR no_faces), 0) AS waiting FROM ($waiting)',
      parameters,
    );
    final total = row['total'] as int;
    return LabelProgress(done: total - (row['waiting'] as int), total: total);
  }

  /// All images, with what of [wanted] is missing.
  Future<Condition> _toRecognize(Recognition wanted) async {
    final (shown, parameters) = wanted.faces ? await _shown() : ('0', const <Object?>[]);
    return (
      'SELECT id, media_id, kind, volume, path, modified, size, label_state, face_state, '
          '${wanted.labels ? 'label_state < $labelAttempts' : '0'} AS no_labels, '
          // Nobody is looked for in hidden photos (PEO-13).
          '(face_state < $labelAttempts AND $shown) AS no_faces FROM photo WHERE $_isImage',
      parameters,
    );
  }

  @override
  Future<List<LabelJob>> photosToLabel(int limit, Recognition wanted) async {
    final (waiting, parameters) = await _toRecognize(wanted);
    final rows = await _db.getAll(
      'SELECT * FROM ($waiting) WHERE no_labels OR no_faces '
      'ORDER BY max(no_labels * label_state, no_faces * face_state), modified DESC LIMIT ?',
      [...parameters, limit],
    );
    return [
      for (final row in rows)
        LabelJob(
          id: PhotoId(row['id'] as int),
          uri: await _uriOf(row),
          modified: row['modified'] as int,
          size: row['size'] as int?,
          wanted: (labels: row['no_labels'] == 1, faces: row['no_faces'] == 1),
        ),
    ];
  }

  @override
  Future<void> saveLabels(LabelJob job, List<String> labels) async {
    await _db.execute(
      'UPDATE photo SET labels = ?, label_state = $_labelled WHERE id = ? AND modified = ? AND size IS ?',
      [labels.join(' '), job.id.value, job.modified, job.size],
    );
    _changeSoon();
  }

  /// Search, details and persons follow now and then, not with each photo (LIB-7).
  void _changeSoon() => _labelTimer ??= Timer(_labelRefresh, () {
    _labelTimer = null;
    _changes.add(null);
  });

  @override
  Future<void> countLabelFailure(LabelJob job) => _db.execute(
    'UPDATE photo SET label_state = label_state + 1 WHERE id = ? AND label_state < $labelAttempts',
    [job.id.value],
  );

  @override
  Future<Duration?> stoppedAt(PhotoId id) async {
    final row = await _db.getOptional('SELECT stopped_at FROM photo WHERE id = ?', [id.value]);
    return switch (row?['stopped_at']) {
      final int position => Duration(milliseconds: position),
      _ => null,
    };
  }

  @override
  Future<void> saveStoppedAt(PhotoId id, Duration? position) =>
      _db.execute('UPDATE photo SET stopped_at = ? WHERE id = ?', [position?.inMilliseconds, id.value]);

  @override
  Future<void> forgetLabels() => _db.execute('UPDATE photo SET label_state = 0 WHERE label_state > 0');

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
        '(SELECT group_concat(tag, char(31)) FROM photo_tag WHERE photo_id = photo.id) END, town, labels, '
        '${await people.namesOfPersons('char(31)')} FROM photo WHERE $shown';
    final names = await _namesOf(await _usedTowns());
    final places = {for (final MapEntry(:key, :value) in names.entries) key: value.parts};
    return _db.readLock((tx) => tx.computeWithDatabase(_collectWords(sql, parameters, places, _labelTexts)));
  }

  static Future<List<SearchWord>> Function(CommonDatabase) _collectWords(
    String sql,
    List<Object?> parameters,
    Map<int, List<String>> places,
    LabelTexts labels,
  ) => (db) async {
    final collector = WordCollector();
    for (final row in db.select(sql, parameters).rows) {
      collector.add(
        folder: row[0]! as String,
        name: p.posix.basename(row[1]! as String),
        tags: (row[2] as String?)?.split('\u001F') ?? const [],
        places: places[row[3]] ?? const [],
        labels: labels.of(row[4] as String?),
        persons: (row[5] as String?)?.split('\u001F') ?? const [],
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

  Future<String> _fileOf(SavedAlbumId album) => pathOf(PhotoFolder(volume: album.volume, path: album.path, count: 0));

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
  Future<List<PhotoFolder>> _allFolders() => _readFolders(_isPresent, const []);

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

  Future<Map<int, Map<String, dynamic>>> _rowsOf(List<PhotoId> ids, {String where = _isPresent}) async => {
    for (final row in await _db.getAll(
      'SELECT id, media_id, kind, volume, path, origin, mime_type, known, taken_entered, $metadataColumns FROM photo '
      'WHERE $where AND id IN (SELECT value FROM json_each(?))',
      [_idList(ids)],
    ))
      row['id'] as int: row,
  };

  static bool _holdsMetadata(Map<String, dynamic> row) => _writableTypes.contains(row['mime_type']);

  @override
  Future<int> libraryOnlyCount(List<PhotoId> ids) async =>
      (await _rowsOf(ids)).values.where((row) => !_holdsMetadata(row)).length;

  @override
  Future<int> incompleteCount(List<PhotoId> ids) async => (await _rowsOf(ids)).values.where((row) {
    if (_holdsMetadata(row)) return false;
    // Nothing is read from these files, so it all comes from the user, but the date only if that is noted.
    final PhotoMetadata(:title, :description, :latitude, :rating, :tags) = metadataOf(row);
    return title != null ||
        description != null ||
        latitude != null ||
        (rating ?? 0) > 0 ||
        row['taken_entered'] == 1 ||
        (tags ?? const []).any((tag) => !isSameTag(tag, favoriteTag));
  }).length;

  @override
  Future<List<PhotoFailure>> checkWritable(List<PhotoId> ids, {bool everyFormat = false}) async {
    final (rows, roots) = await (_rowsOf(ids), _index.volumes()).wait;
    final files = [
      for (final row in rows.values)
        if (everyFormat || _holdsMetadata(row)) row,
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

  /// Runs [work] on each of [ids] that [where] fits, until it is cancelled. A photo it fails for stays as it is.
  ///
  /// [work] adds the full paths the system has to look at again.
  Future<ChangeReport> _forEach(
    List<PhotoId> ids,
    Future<void> Function(Map<String, dynamic> row, String root, _Paths paths) work, {
    String where = _isPresent,
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _updater.exclusive(() async {
    final (rows, roots) = await (_rowsOf(ids, where: where), _index.volumes()).wait;
    final failures = <PhotoFailure>[];
    final paths = _Paths();
    var done = 0;
    for (final (i, id) in ids.indexed) {
      if (isCancelled?.call() ?? false) break;
      final row = rows[id.value];
      final root = roots[row?['volume']];
      final name = (row?['origin'] ?? row?['path'] ?? '') as String;
      if (row == null || root == null) {
        failures.add(PhotoFailure(name, FailureReason.missing));
      } else {
        try {
          await work(row, root, paths);
          done++;
        } on FileSystemException catch (e, s) {
          _log.warning('A file could not be changed: ${e.osError?.message ?? e.message}', null, s);
          failures.add(PhotoFailure(name, failureReasonOf(e)));
        } on PlatformException catch (e, s) {
          _log.warning('The system refused to change a photo: ${e.code}', null, s);
          failures.add(PhotoFailure(name, FailureReason.other));
        }
      }
      onProgress?.call(i + 1);
    }
    if (done > 0) {
      // The library knows it all already. The system may take a while.
      _changes.add(null);
      if (paths.isNotEmpty) await _scan(changed: paths.changed, goneFiles: paths.gone);
    }
    return ChangeReport(done: done, total: ids.length, failures: failures);
  });

  /// A place in [folder] for a file called [name] that nothing is at (OPS-3).
  static Future<String> _freePath(String root, String folder, String name) async {
    String at(String name) => folder.isEmpty ? name : '$folder/$name';
    return at(await freeName(name, (name) => isTaken(p.posix.join(root, at(name)))));
  }

  /// When photos in [folder] go missing: now, if a `.nomedia` hides them from the media index (OPS-24).
  Future<int?> _missingIn(String root, String folder) async =>
      await isInNoMedia(root, folder) ? _now().millisecondsSinceEpoch ~/ 1000 : null;

  @override
  Future<ChangeReport> copyPhotos(
    List<PhotoId> ids,
    PhotoFolder folder, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _transfer(ids, folder, isCopy: true, onProgress: onProgress, isCancelled: isCancelled);

  @override
  Future<ChangeReport> movePhotos(
    List<PhotoId> ids,
    PhotoFolder folder, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _transfer(ids, folder, isCopy: false, onProgress: onProgress, isCancelled: isCancelled);

  Future<ChangeReport> _transfer(
    List<PhotoId> ids,
    PhotoFolder folder, {
    required bool isCopy,
    required void Function(int done)? onProgress,
    required bool Function()? isCancelled,
  }) => _forEach(ids, onProgress: onProgress, isCancelled: isCancelled, (row, root, paths) async {
    final target = (await _index.volumes())[folder.volume];
    if (target == null) throw const FileSystemException('The storage is not there');
    final from = Place(row['volume'] as String, root, row['path'] as String);
    // It is there already.
    if (!isCopy && PhotoFolder(volume: from.volume, path: from.folder, count: 0).key == folder.key) return;
    // It may have been removed since it was chosen.
    await createFolderAt(p.posix.join(target, folder.path));
    final to = Place(folder.volume, target, await _freePath(target, folder.path, p.posix.basename(from.path)));
    final missing = await _missingIn(target, folder.path);
    final id = row['id'] as int;
    if (isCopy) {
      await _transfers.copy(id, from, to, missingSince: missing);
    } else {
      await _transfers.move(id, from, to, missingSince: missing);
      paths.gone.add(from.file);
    }
    paths.changed.add(to.file);
  });

  @override
  Future<void> renamePhoto(PhotoId id, String name) => _change(() async {
    final (rows, roots) = await (_rowsOf([id]), _index.volumes()).wait;
    final row = rows[id.value];
    final root = roots[row?['volume']];
    if (row == null || root == null) throw const FolderException(FolderProblem.failed, 'The photo is gone');
    final from = Place(row['volume'] as String, root, row['path'] as String);
    final renamed = renamedPhoto(p.posix.basename(from.path), name);
    final to = Place(from.volume, root, from.folder.isEmpty ? renamed : '${from.folder}/$renamed');
    if (to.path == from.path) return;
    // Another case of the same name is the same file.
    if (to.path.toLowerCase() != from.path.toLowerCase() && await isTaken(to.file)) {
      throw const FolderException(FolderProblem.exists);
    }
    await _transfers.move(id.value, from, to, missingSince: null);
    _changes.add(null);
    await _scan(changed: [to.file], goneFiles: [from.file]);
  });

  @override
  Future<ChangeReport> deletePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _forEach(ids, onProgress: onProgress, isCancelled: isCancelled, (row, root, paths) async {
    final path = row['path'] as String;
    await _transfers.delete(row['id'] as int, root: root, path: path, uri: await _uriOf(row));
    // The bin of the system is its own work.
    if (!_recycleBin.cleansItself) paths.gone.add(p.posix.join(root, path));
  });

  @override
  Future<ChangeReport> restorePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _forEach(where: _isBinned, ids, onProgress: onProgress, isCancelled: isCancelled, (row, root, paths) async {
    final from = Place(row['volume'] as String, root, row['path'] as String);
    final origin = Place(from.volume, root, row['origin'] as String);
    await createFolderAt(p.posix.join(root, origin.folder));
    final to = Place(from.volume, root, await _freePath(root, origin.folder, p.posix.basename(origin.path)));
    await _transfers.move(row['id'] as int, from, to, missingSince: await _missingIn(root, origin.folder));
    await _recycleBin.tidy(root, from.path);
    paths.gone.add(from.file);
    paths.changed.add(to.file);
  });

  @override
  Future<ChangeReport> erasePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _forEach(where: _isBinned, ids, onProgress: onProgress, isCancelled: isCancelled, (row, root, paths) async {
    final path = row['path'] as String;
    // Only what lies in a bin is ever deleted for good.
    if (binnedFileOf(path) == null) throw const FileSystemException('The photo is not in the recycle bin');
    final file = p.posix.join(root, path);
    await deleteFile(file);
    await _transfers.forget(row['id'] as int);
    await _recycleBin.tidy(root, path);
    paths.gone.add(file);
  });

  @override
  Future<PhotoGroup> binContent() async =>
      (await _groups(_isBinned, const [], by: const [])).firstOrNull?.$2 ?? PhotoGroup.empty;

  @override
  Future<Map<PhotoId, int>> binExpiries() async => {
    for (final row in await _db.getAll('SELECT id, expires FROM photo WHERE $_isBinned'))
      PhotoId(row['id'] as int): row['expires'] as int,
  };

  static const _cleanedKey = 'bin.cleaned';

  @override
  Future<void> cleanRecycleBin() async {
    if (_recycleBin.cleansItself) return;
    final now = _now().millisecondsSinceEpoch ~/ 1000;
    final last = await _db.getOptional('SELECT value FROM setting WHERE key = ?', [_cleanedKey]);
    if (int.tryParse(last?['value'] as String? ?? '') case final last?
        when last <= now && now - last < Duration.secondsPerDay) {
      return;
    }
    final old = await _db.getAll('SELECT id FROM photo WHERE $_isBinned AND expires <= ?', [now]);
    if (old.isNotEmpty) {
      final report = await erasePhotos([for (final row in old) PhotoId(row['id'] as int)]);
      _log.info('${report.done} photos were in the recycle bin for $binDays days');
    }
    await _db.execute('INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)', [_cleanedKey, '$now']);
  }

  /// Completes or undoes the copy or move during which the app was killed. To be called before the first update.
  Future<void> finishInterrupted() async => _transfers.finishInterrupted(await _index.volumes());

  @override
  Future<bool> isListed(PhotoId id) async {
    final (shown, parameters) = await _shown();
    return await _db.getOptional('SELECT 1 FROM photo WHERE $shown AND id = ?', [...parameters, id.value]) != null;
  }

  @override
  Future<FailureReason?> checkFolder(PhotoFolder folder) async {
    final root = (await _index.volumes())[folder.volume];
    if (root == null) return FailureReason.missing;
    // A folder that is not there is made with the first photo, so the one above it counts.
    var path = p.posix.join(root, folder.path);
    while (p.posix.isWithin(root, path) && !await isTaken(path)) {
      path = p.posix.dirname(path);
    }
    return checkWritableFolder(path);
  }

  @override
  Future<bool> isShown(String uri) async {
    final mediaId = int.tryParse(p.posix.basename(uri));
    final (shown, parameters) = await _shown();
    return await _db.getOptional('SELECT 1 FROM photo WHERE $shown AND media_id = ?', [...parameters, mediaId]) != null;
  }

  @override
  Future<String> pathOf(PhotoFolder folder) async {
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
  Future<void> _scan({
    List<String> changed = const [],
    List<String> gone = const [],
    List<String> goneFiles = const [],
  }) async {
    try {
      await _index.scan(changed: changed, gone: gone, goneFiles: goneFiles);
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
    final path = await pathOf(folder);
    if (await isTaken(path)) throw const FolderException(FolderProblem.exists);
    await createFolderAt(path);
    return folder;
  });

  @override
  Future<PhotoFolder> renameFolder(PhotoFolder folder, String text) => _change(() async {
    final to = PhotoFolder(volume: folder.volume, path: renamedPath(folder, text), count: folder.count);
    if (to.path == folder.path) return to;
    // Another case of the same name is the same folder.
    if (to.key != folder.key && await isTaken(await pathOf(to))) throw const FolderException(FolderProblem.exists);
    return _moveFolder(folder, to);
  });

  @override
  Future<PhotoFolder> freePlaceIn(
    PhotoFolder parent,
    PhotoFolder folder, {
    Iterable<PhotoFolder> planned = const [],
  }) async {
    final wanted = folderInside(parent, folder);
    final name = p.posix.basename(wanted.path);
    final plannedKeys = {for (final other in planned) other.key};
    var place = wanted;
    for (var number = 1; plannedKeys.contains(place.key) || await isTaken(await pathOf(place)); number++) {
      place = folderInside(parent, folder, name: '$name($number)');
    }
    return place;
  }

  @override
  Future<PhotoFolder> moveFolderInto(PhotoFolder parent, PhotoFolder folder) => _change(() async {
    if (parent.volume != folder.volume) throw const FolderException(FolderProblem.failed, 'Another storage');
    if (folderInside(parent, folder).key == folder.key) return folder;
    return _moveFolder(folder, await freePlaceIn(parent, folder));
  });

  /// Gives [folder] the path of [to] on the same volume, where nothing is yet.
  Future<PhotoFolder> _moveFolder(PhotoFolder folder, PhotoFolder to) async {
    final (oldPath, newPath) = (await pathOf(folder), await pathOf(to));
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
  }

  @override
  Future<bool> removeEmptyFolder(PhotoFolder folder) => _change(() async {
    final path = await pathOf(folder);
    final isRemoved = await removeIfEmpty(path);
    if (isRemoved) await _scan(gone: [path]);
    return isRemoved;
  });

  @override
  Future<void> setHiddenFromAllApps(PhotoFolder folder, {required bool isHidden}) => _change(() async {
    final path = await pathOf(folder);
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
        if (latitude == null || longitude == null) return null;
        final (place, address) = await _placeOf(row, looksAround: false);
        final parts = [?address, ...?place?.parts];
        return PlaceValue(latitude, longitude, name: parts.isEmpty ? null : parts.take(2).join(', '));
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

  /// Town and address of a photo. The address may be that of another photo taken nearby.
  Future<(PlaceNames?, String?)> _placeOf(Map<String, dynamic> row, {required bool looksAround}) async {
    final town = row['town'] as int?;
    final names = town == null || town < 0 ? null : (await _namesOf([town]))[town];
    if (row['address'] case final int id) {
      final known = await _db.getOptional('SELECT text FROM address WHERE id = ?', [id]);
      return (names, known?['text'] as String?);
    }
    if ((row['latitude'], row['longitude']) case (final double latitude, final double longitude) when looksAround) {
      final near = await _addressAt(latitude, longitude);
      if (near != null) await _db.execute('UPDATE photo SET address = ? WHERE id = ?', [near.id, row['id']]);
      return (names, near?.text);
    }
    return (names, null);
  }

  @override
  Future<Uint8List> preview(PhotoId id, int size, {bool Function()? isWanted}) =>
      _previews.add(() => _makePreview(id, size), size: size, isWanted: isWanted);

  Future<Uint8List> _makePreview(PhotoId id, int size) async {
    if (_foreign[id.value] case (:final file, :final kind)?) {
      return _open(id, (_) => _index.preview(file.uri, isVideo: kind == PhotoKind.video, size: size));
    }
    final row = await _db.getOptional('SELECT media_id, kind, volume, path FROM photo WHERE id = ?', [id.value]);
    if (row == null) throw const PhotoUnavailable('not in the library');
    try {
      return await _index.preview(await _uriOf(row), isVideo: row['kind'] == PhotoKind.video.index, size: size);
    } on PlatformException catch (e) {
      // The file may be gone without a word from the system (LIB-9).
      unawaited(_updater.update());
      throw PhotoUnavailable(e.code);
    }
  }

  /// A photo the media index does not know, as in the app's own bin, is reached by its path.
  Future<String> _uriOf(Map<String, dynamic> row) async {
    final mediaId = row['media_id'] as int;
    if (mediaId != 0) return _index.uriOf(mediaId, isVideo: row['kind'] == PhotoKind.video.index);
    final root = (await _index.volumes())[row['volume']];
    if (root == null) throw const PhotoUnavailable('its storage is not there');
    return Uri.file(p.posix.join(root, row['path'] as String)).toString();
  }

  @override
  Future<PhotoAddress> address(PhotoId id) async => (await addressesOf([id])).single;

  @override
  Future<List<PhotoAddress>> addressesOf(List<PhotoId> ids) async {
    final rows = {
      for (final row in await _db.getAll(
        'SELECT id, media_id, kind, mime_type, volume, path FROM photo WHERE id IN (SELECT value FROM json_each(?))',
        [_idList(ids)],
      ))
        row['id'] as int: row,
    };
    return [
      for (final id in ids)
        if (rows[id.value] case final row?)
          PhotoAddress(
            uri: await _uriOf(row),
            mimeType: row['mime_type'] as String? ?? (row['kind'] == PhotoKind.video.index ? 'video/*' : 'image/*'),
          )
        else if (_foreign[id.value] case (:final file, :final kind)?)
          PhotoAddress(uri: file.uri, mimeType: file.mimeType ?? '${kind.name}/*')
        else
          throw const PhotoUnavailable('not in the library'),
    ];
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
  Future<int> countVideos(List<PhotoId> ids) async {
    final row = await _db.get(
      'SELECT count(*) AS videos FROM photo '
      'WHERE kind = ${PhotoKind.video.index} AND id IN (SELECT value FROM json_each(?))',
      [_idList(ids)],
    );
    return row['videos'] as int;
  }

  @override
  Future<MotionClip?> motionClip(PhotoId id) async {
    final row = await _db.getOptional('SELECT volume, path FROM photo WHERE id = ?', [id.value]);
    if (row == null) throw const PhotoUnavailable('not in the library');
    final root = (await _index.volumes())[row['volume']];
    if (root == null) throw const PhotoUnavailable('its storage is not there');
    try {
      return await _findClip(p.posix.join(root, row['path'] as String));
    } on FormatException catch (e) {
      throw PhotoUnavailable(e.message);
    } on FileSystemException catch (e) {
      throw PhotoUnavailable(e.osError?.message ?? e.message);
    }
  }

  @override
  Future<PhotoDetails?> details(PhotoId id) async {
    if (_foreign[id.value] case (:final file, kind: _)?) {
      return PhotoDetails(folder: '', name: file.name, size: file.size, tags: const []);
    }
    final row = await _db.getOptional(
      'SELECT id, volume, path, origin, kind, size, width, height, modified, media_id, town, address, labels, '
      '$metadataColumns FROM photo WHERE id = ?',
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
    // A deleted photo is shown with the place it goes back to.
    final file = row['origin'] as String? ?? path;
    final (place, address) = await _placeOf(row, looksAround: true);
    return PhotoDetails(
      folder: p.posix.dirname(file) == '.' ? '' : p.posix.dirname(file),
      name: p.posix.basename(file),
      size: row['size'] as int?,
      width: positive('width'),
      height: positive('height'),
      taken: metadata.taken,
      modified: modified == null ? null : DateTime.fromMillisecondsSinceEpoch(modified * 1000),
      latitude: metadata.latitude,
      longitude: metadata.longitude,
      place: place,
      address: address,
      title: metadata.title,
      description: metadata.description,
      tags: metadata.tags ?? const [],
      labels: _labelTexts.of(row['labels'] as String?),
      rating: metadata.rating,
      camera: isVideo ? const CameraData() : await _cameraData(volume, path),
      video: isVideo ? await _videoData(row) : null,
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

  Future<VideoData?> _videoData(Map<String, dynamic> row) async {
    try {
      return await _index.videoData(await _uriOf(row));
    } on PlatformException catch (e) {
      _log.warning('The values of a video could not be read: ${e.code}');
      return null;
    }
  }
}

/// Full paths of files for the media index.
class _Paths {
  /// New or changed files.
  final changed = <String>[];

  /// Files that are not there any more.
  final gone = <String>[];

  bool get isNotEmpty => changed.isNotEmpty || gone.isNotEmpty;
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
