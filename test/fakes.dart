import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/address_service.dart';
import 'package:simplyphoto/platform/background_work.dart';
import 'package:simplyphoto/platform/device_service.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/photo_recognizer.dart';
import 'package:simplyphoto/platform/pinning_service.dart';
import 'package:simplyphoto/platform/problem_source.dart';
import 'package:simplyphoto/platform/request_service.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/platform/text_file.dart';
import 'package:simplyphoto/platform/video_playback.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/auto_tagger.dart';
import 'package:simplyphoto/shared/copy_or_move.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_views.dart';

/// A PNG of one pixel.
final Uint8List onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// All permissions on a current Android.
const fullAccess = AccessState(sdk: 36, images: true, videos: true, allFiles: true);

class FakeAccess implements AccessService {
  FakeAccess(this.now, {this.afterMedia, this.afterAllFiles});

  AccessState now;
  AccessState? afterMedia;
  AccessState? afterAllFiles;
  final calls = <String>[];

  @override
  Future<AccessState> state() async => now;

  @override
  Future<AccessState> requestMedia() async {
    calls.add('media');
    return now = afterMedia ?? now;
  }

  @override
  Future<AccessState> openAllFiles() async {
    calls.add('allFiles');
    return now = afterAllFiles ?? now;
  }
}

class FakeIndex implements MediaIndex {
  List<MediaRow> rows = [];
  String? currentVersion;
  int reads = 0;
  int pages = 0;
  Object? failure;
  // A folder that is on no machine. `/root` is one on Linux, where nobody else may look into it.
  Map<String, String> roots = {'primary': '/no-such-volume'};
  final changed = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => changed.stream;

  @override
  Future<String?> version() async => currentVersion;

  /// `null` is another one each time.
  String? currentFingerprint;
  int _fingerprints = 0;

  @override
  Future<String> fingerprint() async => currentFingerprint ?? '${_fingerprints++}';

  @override
  Future<Map<String, String>> volumes() async => roots;

  @override
  Stream<List<MediaRow>> read({required int pageSize}) async* {
    reads++;
    for (var i = 0; i < rows.length; i += pageSize) {
      pages++;
      yield rows.sublist(i, i + pageSize > rows.length ? rows.length : i + pageSize);
      if (failure case final failure?) throw failure;
    }
  }

  @override
  Future<Uint8List> preview(String uri, {required bool isVideo, required int size}) =>
      throw PlatformException(code: 'FileNotFoundException');

  @override
  String uriOf(int mediaId, {required bool isVideo}) => 'test://${isVideo ? 'video' : 'image'}/$mediaId';

  @override
  Future<Uint8List> screenImage(String uri, {required int maxWidth, required int maxHeight}) async => onePixel;

  @override
  Future<Uint8List?> imagePart(String uri, PhotoPart part, {required int maxPixels}) async => null;

  @override
  Future<Uint8List?> animation(String uri) async => null;

  @override
  Future<VideoData> videoData(String uri) async => const VideoData(bitrate: 1000000);

  /// Album files: path, and modification time in seconds.
  Map<String, int> albumFiles = {};

  @override
  Future<List<({String volume, String path, int modified})>> filesNamed(String extension) async => [
    for (final MapEntry(key: path, value: modified) in albumFiles.entries)
      if (path.endsWith(extension)) (volume: 'primary', path: path, modified: modified),
  ];

  final scans = <String>[];
  void Function()? onScan;

  @override
  Future<void> scan({
    List<String> changed = const [],
    List<String> gone = const [],
    List<String> goneFiles = const [],
  }) async {
    scans.add('changed $changed gone ${[...gone, ...goneFiles]}');
    onScan?.call();
  }

  @override
  Future<bool> hasRecycleBin() async => true;

  /// Does the work of the system's recycle bin.
  Future<String> Function(String uri)? onTrash;

  @override
  Future<String> trash(String uri) async =>
      await onTrash?.call(uri) ?? (throw PlatformException(code: 'SecurityException'));
}

/// For photos that are only made up: every file is there.
Future<Set<String>> nothingMissing(String root, List<String> paths) async => const {};

MediaRow mediaRow(
  int id,
  String path, {
  int? modified = 1000,
  int? taken,
  int? expires,
  int? size = 10,
  int? width = 4,
  int? height = 3,
  bool isVideo = false,
  String mimeType = 'image/jpeg',
}) => MediaRow(
  mediaId: id,
  volume: 'primary',
  path: path,
  isVideo: isVideo,
  mimeType: mimeType,
  size: size,
  width: width,
  height: height,
  modified: modified,
  taken: taken,
  duration: isVideo ? 5000 : null,
  expires: expires,
);

/// The content of a folder with numbered photos, the newest at [time].
FolderContent folderContent(
  String path, {
  String volume = 'primary',
  int images = 0,
  int videos = 0,
  int time = 1000,
  int bytes = 1000,
}) {
  CoverPhoto photo(int id, PhotoKind kind) =>
      CoverPhoto(PhotoEntry(id: PhotoId(id), kind: kind, modified: 1, duration: null), time);
  return FolderContent(
    folder: PhotoFolder(volume: volume, path: path, count: images + videos),
    images: images,
    videos: videos,
    bytes: bytes,
    cover: [
      for (var i = 0; i < images && i < coverSize; i++) photo(i + 1, PhotoKind.image),
      for (var i = 0; i < videos && i < coverSize; i++) photo(100 + i, PhotoKind.video),
    ],
  );
}

class MemorySettings implements SettingsStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakeRequests implements RequestService {
  FakeRequests([this.request]);

  /// What the app is started for.
  AppRequest? request;
  final sent = StreamController<AppRequest?>.broadcast();

  /// The content of album files.
  String text = '';

  /// Only so many photos can be handed over.
  int most = 1000;
  final answers = <Object>[];
  int left = 0;
  int cancelled = 0;

  @override
  Future<AppRequest?> first() async => request;

  @override
  Stream<AppRequest?> get later => sent.stream;

  @override
  Future<String> readText(ForeignFile file) async => text;

  @override
  Future<void> answerPhotos(List<PhotoAddress> photos) async {
    if (photos.length > most) throw TooManyToShare(most);
    answers.add([for (final photo in photos) photo.uri]);
  }

  @override
  Future<void> answerPosition(GeoPosition position) async => answers.add(position.link);

  @override
  Future<void> cancel() async => cancelled++;

  @override
  Future<void> leave() async => left++;

  @override
  Future<bool> updateApp() async => false;

  @override
  void answerUpdates(Future<void> Function() update) {}
}

class FakePhotos implements PhotoRepository {
  FakePhotos(int count) : ids = [for (var i = 1; i <= count; i++) i];

  List<int> ids;
  SortValue? value;
  final orders = <SortOrder>[];
  final changed = StreamController<void>.broadcast();

  /// Numbers of the photos that are videos.
  Set<int> videos = {1};
  Set<int> unreadable = {};
  late final rebuilt = Completer<void>();
  int rebuilds = 0;
  LibraryOptions _options = const LibraryOptions();

  @override
  LibraryOptions get options => _options;

  @override
  set options(LibraryOptions value) {
    _options = value;
    changed.add(null);
  }

  @override
  Future<Uint8List> screenImage(PhotoId id, {required int maxWidth, required int maxHeight}) async =>
      unreadable.contains(id.value) ? throw const PhotoUnavailable('test') : onePixel;

  @override
  Future<Uint8List?> imagePart(PhotoId id, PhotoPart part, {required int maxPixels}) async => null;

  @override
  Future<Uint8List?> animation(PhotoId id) async => animated.contains(id.value) ? _twoFrames : null;

  /// Photos with a clip inside.
  Set<int> motions = {};

  /// What [motionClip] finds.
  MotionClip? clip = const MotionClip(offset: 100, length: 50);

  @override
  Future<int> countVideos(List<PhotoId> ids) async => ids.where((id) => videos.contains(id.value)).length;

  @override
  Future<MotionClip?> motionClip(PhotoId id) async => finding ?? clip;

  /// Answers later instead of [clip].
  Future<MotionClip?>? finding;

  /// Photos that are animated GIFs.
  Set<int> animated = {};

  static final _twoFrames = Uint8List.fromList(const [
    71,
    73,
    70,
    56,
    57,
    97,
    1,
    0,
    1,
    0,
    128,
    0,
    0,
    0,
    0,
    0,
    255,
    255,
    255,
    33,
    255,
    11,
    78,
    69,
    84,
    83,
    67,
    65,
    80,
    69,
    50,
    46,
    48,
    3,
    1,
    0,
    0,
    0,
    33,
    249,
    4,
    0,
    10,
    0,
    0,
    0,
    44,
    0,
    0,
    0,
    0,
    1,
    0,
    1,
    0,
    0,
    2,
    2,
    68,
    1,
    0,
    33,
    249,
    4,
    0,
    10,
    0,
    0,
    0,
    44,
    0,
    0,
    0,
    0,
    1,
    0,
    1,
    0,
    0,
    2,
    2,
    68,
    1,
    0,
    59,
  ]);

  /// Numbers of the images still to be recognized.
  List<int> unlabelled = [];
  final labels = <int, List<String>>{};
  final labelFailures = <int>[];
  int forgotten = 0;
  @override
  bool isReading = false;
  @override
  bool isFilling = false;

  @override
  final FakePeople people = FakePeople();

  @override
  Future<LabelProgress> labelProgress(Recognition wanted) async => LabelProgress(
    done: ids.length - {...wanted.labels ? unlabelled : <int>[], ...wanted.faces ? people.unseen : <int>[]}.length,
    total: ids.length,
  );

  @override
  Future<List<LabelJob>> photosToLabel(int limit, Recognition wanted) async => [
    for (final id in {...wanted.labels ? unlabelled : <int>[], ...wanted.faces ? people.unseen : <int>[]}.take(limit))
      LabelJob(
        id: PhotoId(id),
        uri: 'test://$id',
        modified: 1,
        size: 1,
        wanted: (labels: wanted.labels && unlabelled.contains(id), faces: wanted.faces && people.unseen.contains(id)),
      ),
  ];

  @override
  Future<void> saveLabels(LabelJob job, List<String> labels) async {
    unlabelled.remove(job.id.value);
    this.labels[job.id.value] = labels;
  }

  @override
  Future<void> countLabelFailure(LabelJob job) async {
    labelFailures.add(job.id.value);
    unlabelled.remove(job.id.value);
    if (labelFailures.where((id) => id == job.id.value).length < labelAttempts) unlabelled.add(job.id.value);
  }

  @override
  Future<void> forgetLabels() async => forgotten++;

  /// Where videos were stopped.
  final stopped = <int, Duration?>{};

  @override
  Future<Duration?> stoppedAt(PhotoId id) async => stopped[id.value];

  @override
  Future<void> saveStoppedAt(PhotoId id, Duration? position) async => stopped[id.value] = position;

  /// Street addresses of photos.
  final addresses = <int, String>{};

  /// Positions of photos come from [metadata].
  @override
  Future<PhotoPositions> positions(PhotoSource source) async {
    sources.add(source);
    final ids = [
      for (final id in switch (source) {
        ChosenPhotos(:final ids) => ids,
        FilteredPhotos(:final filter) when !filter.isEmpty => filtered,
        _ => this.ids,
      })
        if (metadata[id]?.latitude != null) id,
    ];
    return PhotoPositions(
      ids: Int64List.fromList(ids),
      latitudes: Float64List.fromList([for (final id in ids) metadata[id]?.latitude ?? 0]),
      longitudes: Float64List.fromList([for (final id in ids) metadata[id]?.longitude ?? 0]),
    );
  }

  @override
  Future<void> saveAddress(PhotoId id, String address) async {
    addresses[id.value] = address;
    changed.add(null);
  }

  @override
  Future<bool> hasAddresses() async => addresses.isNotEmpty;

  @override
  Future<void> deleteAddresses() async => addresses.clear();

  /// What is known about photos, by their number.
  final metadata = <int, PhotoMetadata>{};

  /// What the camera wrote into photos, by their number.
  final cameras = <int, CameraData>{};
  final metadataChanges = <(List<int>, MetadataChange)>[];

  /// Photos whose files cannot be written.
  final protected = <int>{};

  /// Completes before each photo is changed, if set.
  Future<void> Function()? beforeChange;

  List<String> _tagsOf(int id) => metadata[id]?.tags ?? const [];

  @override
  Future<PhotoDetails?> details(PhotoId id) async {
    final known = metadata[id.value] ?? const PhotoMetadata();
    return PhotoDetails(
      folder: 'DCIM/Camera',
      name: '${id.value}.jpg',
      title: known.title,
      description: known.description,
      taken: known.taken,
      latitude: known.latitude,
      longitude: known.longitude,
      place: known.latitude == null ? null : const PlaceNames(town: 'Siena', region: 'Tuscany', country: 'Italy'),
      address: addresses[id.value],
      rating: known.rating,
      tags: _tagsOf(id.value),
      camera: cameras[id.value] ?? const CameraData(),
    );
  }

  @override
  Future<({PhotoGroup favourites, PhotoGroup tagged})> tagContents() async => (favourites: favourites, tagged: tagged);
  PhotoGroup favourites = PhotoGroup.empty;
  PhotoGroup tagged = PhotoGroup.empty;

  @override
  Future<Map<PhotoId, PhotoMarks>> marks() async => {
    for (final id in metadata.keys)
      if (_tagsOf(id) case final tags when tags.isNotEmpty)
        PhotoId(id): PhotoMarks(
          isFavourite: hasFavorite(tags),
          hasOtherTags: tags.length > (hasFavorite(tags) ? 1 : 0),
        ),
  };

  @override
  Future<Map<String, int>> tagCounts({List<PhotoId>? ids}) async {
    final counts = <String, int>{};
    for (final id in ids ?? [for (final id in metadata.keys) PhotoId(id)]) {
      for (final tag in _tagsOf(id.value)) {
        counts.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  @override
  Future<List<PhotoId>> photosWithTag(String tag) async => [
    for (final id in metadata.keys)
      if (_tagsOf(id).any((other) => isSameTag(other, tag))) PhotoId(id),
  ];

  @override
  Future<int> libraryOnlyCount(List<PhotoId> ids) async => ids.where((id) => videos.contains(id.value)).length;

  /// Photos with data that is not in the file.
  Set<int> incomplete = {};

  @override
  Future<int> incompleteCount(List<PhotoId> ids) async => ids.where((id) => incomplete.contains(id.value)).length;

  @override
  Future<List<PhotoFailure>> checkWritable(List<PhotoId> ids, {bool everyFormat = false}) async => [
    for (final id in ids)
      if (protected.contains(id.value)) PhotoFailure('DCIM/Camera/${id.value}.jpg', FailureReason.protected),
  ];

  @override
  Future<ChangeReport> changeMetadata(
    List<PhotoId> ids,
    MetadataChange change, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) async {
    metadataChanges.add(([for (final id in ids) id.value], change));
    var done = 0;
    final failures = <PhotoFailure>[];
    for (final (i, id) in ids.indexed) {
      await beforeChange?.call();
      if (isCancelled?.call() ?? false) break;
      if (protected.contains(id.value)) {
        failures.add(PhotoFailure('DCIM/Camera/${id.value}.jpg', FailureReason.protected));
      } else {
        metadata[id.value] = change.applyTo(metadata[id.value] ?? const PhotoMetadata());
        done++;
      }
      onProgress?.call(i + 1);
    }
    changed.add(null);
    return ChangeReport(done: done, total: ids.length, failures: failures);
  }

  @override
  Future<PhotoAddress> address(PhotoId id) async => PhotoAddress(uri: 'test://${id.value}', mimeType: 'image/jpeg');

  @override
  Future<List<PhotoAddress>> addressesOf(List<PhotoId> ids) async => [for (final id in ids) await address(id)];

  /// What each filter was asked for, and the photos that fit any filter.
  final filters = <PhotoFilter>[];
  List<int> filtered = [2, 3];
  List<SearchWord> words = const [];
  List<(SavedAlbum, PhotoGroup)> saved = [];

  @override
  Future<int> countOf(PhotoFilter filter) async {
    filters.add(filter);
    return filtered.length;
  }

  @override
  Future<List<SearchWord>> searchWords() async => words;

  @override
  Future<Map<DateTime, int>> days({required bool byTaken}) async => {
    DateTime.utc(2024, 5, 17): 3,
    DateTime.utc(2024, 5, 18): 1,
    DateTime.utc(2023, 1): byTaken ? 5 : 6,
  };

  @override
  Future<List<(SavedAlbum, PhotoGroup)>> savedAlbums() async => saved;

  @override
  Future<bool> hasSavedAlbum(PhotoFolder folder, String name) async =>
      saved.any((album) => album.$1.id == SavedAlbumId(volume: folder.volume, path: '${folder.path}/$name.spalbum'));

  @override
  Future<SavedAlbumId> saveAlbum(PhotoFolder folder, String name, PhotoFilter filter, SortOrder order) async {
    _command('save $name in ${folder.path}');
    final id = SavedAlbumId(volume: folder.volume, path: '${folder.path}/$name.spalbum');
    saved = [
      for (final album in saved)
        if (album.$1.id != id) album,
      (SavedAlbum(id: id, filter: filter, order: order, created: 1), PhotoGroup.empty),
    ];
    changed.add(null);
    return id;
  }

  @override
  Future<SavedAlbumId> renameSavedAlbum(SavedAlbumId album, String name) async {
    _command('rename ${album.name} to $name');
    final renamed = SavedAlbumId(volume: album.volume, path: album.path.replaceFirst(album.name, name));
    saved = [
      for (final (other, photos) in saved)
        if (other.id == album)
          (SavedAlbum(id: renamed, filter: other.filter, order: other.order, created: other.created), photos)
        else
          (other, photos),
    ];
    changed.add(null);
    return renamed;
  }

  @override
  Future<void> deleteSavedAlbum(SavedAlbumId album) async {
    _command('delete ${album.name}');
    saved = [
      for (final other in saved)
        if (other.$1.id != album) other,
    ];
    changed.add(null);
  }

  List<FolderContent> contents = [];
  List<PhotoFolder> allFolders = const [
    PhotoFolder(volume: 'primary', path: 'Pictures', count: 9),
    PhotoFolder(volume: 'primary', path: 'DCIM/Camera', count: 1),
  ];
  List<PhotoFolder> hidden = [];

  /// Folders that exist without photos.
  final emptyFolders = <String>{};
  final sources = <PhotoSource>[];
  final commands = <String>[];

  /// Thrown by the next commands on folders.
  FolderException? refusal;
  Set<String> shownAddresses = {};

  /// Numbers of the photos that other apps name by their path.
  final paths = <String, int>{};
  final foreign = <int, PhotoKind>{};

  /// Called when a folder is to be read. The photos in it may be added to [paths] then.
  void Function(PhotoFolder folder)? onReadFolder;

  @override
  Future<PhotoId?> find(ForeignFile file) async => switch (paths[file.path]) {
    final id? => PhotoId(id),
    null => null,
  };

  @override
  PhotoId openForeign(ForeignFile file, PhotoKind kind) {
    final id = -1 - foreign.length;
    foreign[id] = kind;
    return PhotoId(id);
  }

  @override
  Future<void> readFolder(PhotoFolder folder) async => onReadFolder?.call(folder);

  void _command(String text) {
    if (refusal case final refusal?) throw refusal;
    commands.add(text);
  }

  @override
  Future<bool> isShown(String uri) async => shownAddresses.contains(uri);

  @override
  Future<List<FolderContent>> folderContents() async => contents;

  @override
  Future<List<PhotoFolder>> hiddenFolders() async => hidden;

  @override
  Future<String> pathOf(PhotoFolder folder) async => '/${folder.volume}/${folder.path}';

  @override
  Future<bool> folderExists(PhotoFolder folder) async => emptyFolders.contains(folder.key);

  @override
  Future<PhotoFolder> createFolder(String name) async {
    _command('create $name');
    final folder = PhotoFolder(volume: 'primary', path: 'Pictures/$name', count: 0);
    emptyFolders.add(folder.key);
    return folder;
  }

  /// Paths of folders nothing can be written into.
  final refused = <String>{};

  /// Deleted photos and the second they expire.
  final bin = <int, int>{};

  /// Photos that left the shown album, but are still in the library.
  final elsewhere = <int>{};

  Future<ChangeReport> _files(String text, List<PhotoId> ids, void Function(int id) change) async {
    _command('$text ${[for (final id in ids) id.value].join(' ')}');
    final failures = [
      for (final id in ids)
        if (protected.contains(id.value)) PhotoFailure('DCIM/Camera/${id.value}.jpg', FailureReason.protected),
    ];
    for (final id in ids) {
      if (!protected.contains(id.value)) change(id.value);
    }
    changed.add(null);
    return ChangeReport(done: ids.length - failures.length, total: ids.length, failures: failures);
  }

  @override
  Future<ChangeReport> copyPhotos(
    List<PhotoId> ids,
    PhotoFolder folder, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _files('copy to ${folder.path}', ids, (_) {});

  @override
  Future<ChangeReport> movePhotos(
    List<PhotoId> ids,
    PhotoFolder folder, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _files('move to ${folder.path}', ids, (id) {
    this.ids.remove(id);
    elsewhere.add(id);
  });

  @override
  Future<void> renamePhoto(PhotoId id, String name) async => _command('rename photo ${id.value} to $name');

  @override
  Future<ChangeReport> deletePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _files('bin', ids, (id) {
    this.ids.remove(id);
    bin[id] = DateTime.now().millisecondsSinceEpoch ~/ 1000 + binDays * Duration.secondsPerDay;
  });

  @override
  Future<ChangeReport> restorePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _files('restore', ids, (id) {
    bin.remove(id);
    this.ids = [...this.ids, id]..sort();
  });

  @override
  Future<ChangeReport> erasePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  }) => _files('erase', ids, bin.remove);

  @override
  Future<PhotoGroup> binContent() async =>
      PhotoGroup(images: bin.length, videos: 0, bytes: bin.length * 1000, cover: const []);

  @override
  Future<Map<PhotoId, int>> binExpiries() async => {
    for (final MapEntry(:key, :value) in bin.entries) PhotoId(key): value,
  };

  @override
  Future<void> cleanRecycleBin() async {}

  @override
  Future<bool> isListed(PhotoId id) async => ids.contains(id.value) || elsewhere.contains(id.value);

  @override
  Future<FailureReason?> checkFolder(PhotoFolder folder) async =>
      refused.contains(folder.path) ? FailureReason.protected : null;

  @override
  Future<PhotoFolder> renameFolder(PhotoFolder folder, String text) async {
    _command('rename ${folder.path} to $text');
    return PhotoFolder(volume: folder.volume, path: renamedPath(folder, text), count: folder.count);
  }

  @override
  Future<PhotoFolder> freePlaceIn(
    PhotoFolder parent,
    PhotoFolder folder, {
    Iterable<PhotoFolder> planned = const [],
  }) async {
    final place = folderInside(parent, folder);
    return planned.any((other) => other.key == place.key)
        ? folderInside(parent, folder, name: '${folder.path.split('/').last}(1)')
        : place;
  }

  @override
  Future<PhotoFolder> moveFolderInto(PhotoFolder parent, PhotoFolder folder) async {
    _command('move folder ${folder.path} into ${parent.path}');
    return folderInside(parent, folder);
  }

  @override
  Future<bool> removeEmptyFolder(PhotoFolder folder) async {
    _command('remove ${folder.path}');
    return emptyFolders.remove(folder.key);
  }

  @override
  Future<void> setHiddenFromAllApps(PhotoFolder folder, {required bool isHidden}) async =>
      _command('${isHidden ? 'hide' : 'show'} ${folder.path}');

  @override
  Future<List<PhotoFolder>> folders() async => allFolders;

  @override
  Future<void> rebuild() {
    rebuilds++;
    return rebuilt.future;
  }

  @override
  Stream<void> get changes => changed.stream;

  @override
  Future<PhotoList> photos(PhotoSource source, SortOrder order) async {
    orders.add(order);
    sources.add(source);
    if (source case AlbumPhotos(album: FolderAlbumId(:final folder)) when emptyFolders.contains(folder.key)) {
      return PhotoList.empty();
    }
    final ids = switch (source) {
      ChosenPhotos(:final ids) => ids.where((id) => this.ids.contains(id) || foreign.containsKey(id)).toList(),
      FilteredPhotos() => filtered,
      _ => source.isRecycleBin ? bin.keys.toList() : this.ids,
    };
    return PhotoList(
      ids: Int64List.fromList(ids),
      kinds: Uint8List.fromList([for (final id in ids) videos.contains(id) ? 1 : 0]),
      modified: Int64List(ids.length),
      durations: Int64List(ids.length)..fillRange(0, ids.length > 1 ? 1 : 0, 65000),
      motions: Uint8List.fromList([for (final id in ids) motions.contains(id) ? 1 : 0]),
    );
  }

  @override
  Future<SortValue?> sortValue(PhotoId id, SortField field) async => value;

  @override
  Future<Uint8List> preview(PhotoId id, int size, {bool Function()? isWanted}) async =>
      unreadable.contains(id.value) ? throw const PhotoUnavailable('test') : onePixel;
}

/// Knows Siena and Rome.
class FakePlaces implements PlaceFinder {
  String list = 'one';
  final asked = <String>[];
  final _renamed = StreamController<void>.broadcast();

  static const _towns = [
    (43.32, 11.33, PlaceNames(town: 'Siena', region: 'Tuscany', country: 'Italy')),
    (41.9, 12.5, PlaceNames(town: 'Rome', region: 'Lazio', country: 'Italy')),
  ];

  @override
  String get language => _language;
  String _language = 'en';
  @override
  set language(String value) {
    _language = value;
    _renamed.add(null);
  }

  @override
  Stream<void> get renamed => _renamed.stream;

  @override
  Future<String> stamp() async => list;

  @override
  Future<List<int?>> nearestTowns(PhotoPositions photos) async {
    asked.add('towns ${photos.length}');
    return [
      for (var i = 0; i < photos.length; i++)
        switch (_towns.indexWhere(
          (town) => distanceBetween(town.$1, town.$2, photos.latitudes[i], photos.longitudes[i]) <= townDistance,
        )) {
          -1 => null,
          final town => town,
        },
    ];
  }

  @override
  Future<List<PlaceNames>> namesOfTowns(List<int> towns, {bool isEnglish = false}) async => [
    for (final town in towns)
      if (language == 'it' && !isEnglish && town == 1)
        const PlaceNames(town: 'Roma', region: 'Lazio', country: 'Italia')
      else
        _towns[town].$3,
  ];

  @override
  Future<void> prepareSearch() async => asked.add('prepare');

  @override
  Future<List<PlaceHit>> search(String text, {required int limit}) async {
    asked.add('search $text');
    return [
      for (final (latitude, longitude, names) in _towns)
        if (names.town?.toLowerCase().startsWith(text.toLowerCase()) ?? false)
          PlaceHit(names: names, area: areaAround(latitude, longitude, 3000)),
    ];
  }
}

/// Answers what the test says.
class FakeAddresses implements AddressService {
  final asked = <String>[];
  String? street = 'Via Roma 12';
  Object? failure;

  /// Holds the answer back.
  Future<void>? wait;

  @override
  Future<String?> streetAt(double latitude, double longitude, {required String language}) async {
    asked.add('$latitude $longitude $language');
    await wait;
    if (failure case final failure?) throw failure;
    return street;
  }
}

class FakeLocation implements LocationService {
  /// One for each time somebody began to listen.
  final followers = <StreamController<LocationState>>[];

  bool get isFollowed => followers.isNotEmpty && followers.last.hasListener;

  @override
  Stream<LocationState> follow() {
    final controller = StreamController<LocationState>();
    followers.add(controller);
    return controller.stream;
  }
}

/// A map without images. It moves at once.
class FakeMap implements MapSurface, MapControl {
  bool isPossible = true;

  /// How often a map was put on the screen.
  int starts = 0;
  MapSurfaceView? view;
  MapCamera? camera;

  @override
  Future<bool> isSupported() async => isPossible;

  @override
  Widget build(MapSurfaceView view) {
    this.view = view;
    return _FakeMapWidget(this, view);
  }

  @override
  Future<void> moveTo(MapCamera camera, {required bool isAnimated}) async {
    this.camera = camera;
    view?.onCamera(camera);
  }
}

class _FakeMapWidget extends StatefulWidget {
  const _FakeMapWidget(this.map, this.view);

  final FakeMap map;
  final MapSurfaceView view;

  @override
  State<_FakeMapWidget> createState() => _FakeMapWidgetState();
}

class _FakeMapWidgetState extends State<_FakeMapWidget> {
  @override
  void initState() {
    super.initState();
    widget.map
      ..starts += 1
      ..camera = widget.view.start;
    widget.view.onReady(widget.map);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => GestureDetector(
      key: const ValueKey('map'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) {
        final (latitude, longitude) = (widget.map.camera ?? widget.view.start).positionAt(
          details.localPosition.dx,
          details.localPosition.dy,
          width: box.maxWidth,
          height: box.maxHeight,
        );
        widget.view.onTap(latitude, longitude);
      },
    ),
  );
}

/// Remembers what is to be shown.
class FakeViews implements PhotoViews {
  final calls = <String>[];

  static String _name(PhotoSource source) => switch (source) {
    ChosenPhotos(:final ids) => ids.join(' '),
    FilteredPhotos(:final filter) => '${filter.toJson()}',
    _ => '$source',
  };

  @override
  Future<void> open(
    BuildContext context,
    PhotoScreen view,
    PhotoSource source, {
    required String title,
    SortOrder? order,
  }) async => calls.add('${view.name}: ${_name(source)}');

  @override
  Future<void> choose(BuildContext context, PhotoFilter filter, {required String title, SortOrder? order}) async =>
      calls.add('choose: ${filter.toJson()}');
}

/// App pinning, switched by hand.
class FakePinning implements PinningService {
  final _states = StreamController<bool>.broadcast(sync: true);
  bool usesGestures = false;

  void pin({required bool isPinned}) => _states.add(isPinned);

  @override
  Stream<bool> get states => _states.stream;

  @override
  Future<bool> hasGestures() async => usesGestures;
}

class FakeActions implements PhotoActions {
  final calls = <String>[];
  bool hasEditor = true;
  PhotoPart? wallpaper;

  @override
  Future<void> share(List<PhotoAddress> photos) async {
    if (photos.length > 100) throw const TooManyToShare(100);
    calls.add('share ${photos.map((photo) => photo.uri).join(' ')}');
  }

  String? sharedText;

  @override
  Future<void> shareText(String text, {required String subject}) async => sharedText = text;

  @override
  Future<bool> edit(PhotoAddress photo) async {
    calls.add('edit ${photo.uri}');
    return hasEditor;
  }

  @override
  Future<bool> hasScreenSaver() async => true;

  @override
  Future<void> setScreenSaver(PhotoAddress photo) async => calls.add('screen saver ${photo.uri}');

  String? screenSaver;

  @override
  Future<String?> screenSaverPhoto() async => screenSaver;

  @override
  Future<void> clearScreenSaver() async => screenSaver = null;

  @override
  Future<void> setWallpaper(
    PhotoAddress photo,
    PhotoPart part, {
    required int width,
    required bool home,
    required bool lock,
  }) async {
    wallpaper = part;
    calls.add('wallpaper $width home $home lock $lock');
  }

  @override
  Future<void> keepScreenOn({required bool on}) async => calls.add('screen on $on');

  /// The volume of the phone.
  double loudness = 0.5;

  /// Holds back the answer for as long as it is not completed.
  Completer<void>? volumeAnswer;

  @override
  Future<double> volume() async {
    await volumeAnswer?.future;
    return loudness;
  }

  @override
  Future<void> setVolume(double volume) async => loudness = volume;

  @override
  Future<void> showSystemBars({required bool shown}) =>
      SystemChrome.setEnabledSystemUIMode(shown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);

  bool hasOtherApp = true;

  @override
  Future<bool> hasFileManager() async => hasOtherApp;

  @override
  Future<bool> openFolder(PhotoFolder folder) async {
    calls.add('folder ${folder.path}');
    return hasOtherApp;
  }

  @override
  Future<bool> openInMapApp(double latitude, double longitude) async {
    calls.add('map app $latitude $longitude');
    return hasOtherApp;
  }

  @override
  Future<bool> openPage(Uri page) async {
    calls.add('page $page');
    return hasOtherApp;
  }
}

class MemoryFile implements TextFile {
  String? text;

  @override
  Future<String?> read() async => text;

  @override
  Future<void> write(String text) async => this.text = text;
}

class FakeCommands implements PhotoCommands {
  final calls = <String>[];
  bool answer = true;

  /// Asks the user before a command, if anything.
  Future<void> Function()? question;

  @override
  bool isTelling = false;

  Future<bool> _call(String name, List<PhotoId> ids) async {
    calls.add('$name ${ids.map((id) => id.value).join(' ')}');
    await question?.call();
    return answer;
  }

  @override
  Future<bool> share(BuildContext context, List<PhotoId> ids) => _call('share', ids);

  @override
  Future<bool> toggleFavourite(BuildContext context, List<PhotoId> ids) => _call('favourite', ids);

  @override
  Future<bool> setTags(BuildContext context, List<PhotoId> ids) => _call('tags', ids);

  @override
  Future<bool> editProperties(BuildContext context, List<PhotoId> ids) => _call('properties', ids);

  /// The screen that a map opens, if any.
  Widget? mapScreen;

  @override
  Future<void> showInMap(BuildContext context, List<PhotoId> ids) async {
    await _call('map', ids);
    final screen = mapScreen;
    if (screen == null || !context.mounted) return;
    await Navigator.push(context, MaterialPageRoute<void>(builder: (context) => screen));
  }

  @override
  Future<bool> copy(BuildContext context, List<PhotoId> ids) => _call('copy', ids);

  @override
  Future<bool> move(BuildContext context, List<PhotoId> ids) => _call('move', ids);

  @override
  Future<bool> transferAlbums(BuildContext context, List<Album> albums, FolderTransfer kind) async {
    calls.add('${kind.name} albums ${albums.map((album) => album.name).join(' ')}');
    return answer;
  }

  @override
  Future<bool> rename(BuildContext context, PhotoId id) => _call('rename', [id]);

  /// The album deleted last with its photos.
  AlbumRemoval? removal;

  @override
  Future<bool> delete(BuildContext context, List<PhotoId> ids, {AlbumRemoval? album}) {
    removal = album;
    return _call('delete', ids);
  }

  @override
  Future<bool> removeFromPerson(BuildContext context, int person, List<PhotoId> ids) =>
      _call('removeFromPerson $person', ids);

  @override
  Future<bool> useAsMainFace(BuildContext context, int person, PhotoId id) => _call('useAsMainFace $person', [id]);

  @override
  Future<bool> restore(BuildContext context, List<PhotoId> ids) => _call('restore', ids);

  @override
  Future<bool> erase(BuildContext context, List<PhotoId> ids) => _call('erase', ids);
}

/// Knows only dogs and cars. The photo `test://1` shows a dog, `test://2` a car, and so on in turn.
class FakeRecognizer implements PhotoRecognizer {
  static final _head = utf8.encode(
    '{"version": "1", "length": 5, "labels": [["dog", "animal pet", 0, 0.1, 2], ["car", "vehicle", 0, 0.1, 2], '
    '["house", "building", 0, 0.1, 2], ["lake", "water", 0, 0.1, 2], ["cake", "food", 0, 0.1, 2]]}',
  );

  /// Its words.
  static final vocabulary = LabelVocabulary.decode(
    Uint8List.fromList([
      ...(ByteData(4)..setUint32(0, _head.length, Endian.little)).buffer.asUint8List(),
      ..._head,
      for (var i = 0; i < 5; i++)
        for (var j = 0; j < 5; j++) i == j ? 100 : 0,
    ]),
  );

  final looked = <int>[];
  int releases = 0;
  bool isBroken = false;
  Set<int> unreadable = {};

  /// Called before each photo.
  Future<void> Function(int id)? before;

  @override
  Future<Float32List> look(String uri) async {
    final id = int.parse(uri.split('/').last);
    looked.add(id);
    await before?.call(id);
    if (isBroken) throw const RecognitionFailed('test');
    if (unreadable.contains(id)) throw const UnreadablePhoto('test');
    return Float32List.fromList([for (var i = 0; i < 5; i++) i == (id - 1) % 2 ? 1 : 0]);
  }

  final searched = <int>[];
  bool hasBrokenFaces = false;

  /// Each photo shows one face.
  @override
  Future<List<FoundFace>> findFaces(String uri) async {
    searched.add(int.parse(uri.split('/').last));
    if (hasBrokenFaces) throw const RecognitionFailed('test');
    return [
      FoundFace(
        part: (left: 0.1, top: 0.1, right: 0.3, bottom: 0.4),
        aspectRatio: 1,
        quality: 1,
        vector: Float32List(faceVectorLength)..[0] = 1,
      ),
    ];
  }

  @override
  Future<void> release() async => releases++;
}

/// The person with the number [person] in some photos.
PersonContent fakePerson(int person, {String? name, int count = 9, bool isClear = true, bool isHidden = false}) =>
    PersonContent(
      person: person,
      name: name,
      count: count,
      bytes: 0,
      newest: 0,
      isClear: isClear,
      face: fakeFace(person),
      isHidden: isHidden,
    );

/// A face in the photo [photo].
FacePicture fakeFace(int photo) => FacePicture(
  photo: PhotoEntry(id: PhotoId(photo), kind: PhotoKind.image, modified: 0, duration: null),
  part: (left: 0.25, top: 0.25, right: 0.75, bottom: 0.75),
);

/// Persons as a test sets them.
class FakePeople implements PeopleLibrary {
  @override
  bool isShown = true;

  List<PersonContent> persons = [];

  /// Numbers of the images whose faces are not known.
  List<int> unseen = [];
  final saved = <int, List<FoundFace>>{};
  final failures = <int>[];

  /// What [sameName] and [resembling] answer.
  PersonQuestion? same;
  PersonQuestion? similar;

  /// Commands in the order they came.
  final calls = <Object>[];
  bool hasFailed = false;
  int groupings = 0;
  int scans = 0;

  Future<void> _call(Object call) async {
    if (hasFailed) throw const FormatException('test');
    calls.add(call);
  }

  @override
  Future<List<PersonContent>> contents() async => persons;

  @override
  Future<bool> hasData() async => persons.isNotEmpty;

  @override
  Future<void> deleteAll() async {
    await _call('deleteAll');
    persons = [];
  }

  @override
  Future<void> save(LabelJob job, List<FoundFace> faces) async {
    saved[job.id.value] = faces;
    unseen.remove(job.id.value);
  }

  @override
  Future<void> countFailure(LabelJob job) async {
    failures.add(job.id.value);
    unseen.remove(job.id.value);
    if (failures.where((id) => id == job.id.value).length < labelAttempts) unseen.add(job.id.value);
  }

  @override
  Future<void> scanAgain() async => scans++;

  @override
  Future<void> group() async => groupings++;

  @override
  Future<void> setName(int person, String? name) => _call(('setName', person, name));

  @override
  Future<PersonQuestion?> sameName(int person, String name) async => same;

  @override
  Future<PersonQuestion?> resembling(int person) async => similar;

  @override
  Future<Future<void> Function()> scatter(List<int> persons) async {
    await _call(('scatter', persons.join(' ')));
    return () => _call('gather');
  }

  @override
  Future<void> merge(List<int> persons) {
    similar = null;
    return _call(('merge', persons.join(' ')));
  }

  @override
  Future<void> setHidden(List<int> persons, {required bool isHidden}) =>
      _call((isHidden ? 'hide' : 'show', persons.join(' ')));

  @override
  Future<void> keepApart(PersonQuestion question) {
    similar = null;
    return _call(('keepApart', question.person, question.other));
  }

  /// What [facesOf] answers, `null` if it fails.
  FaceChoice? choice;

  @override
  Future<FaceChoice> facesOf(int person) async => choice ?? (throw const FormatException('test'));

  @override
  Future<void> setMainFace(int person, PhotoId? photo) => _call(('setMainFace', person, photo?.value));

  @override
  Future<void> remove(int person, List<PhotoId> photos) =>
      _call(('remove', person, [for (final id in photos) id.value].join(',')));

  @override
  Future<void> putBack(int person, List<PhotoId> photos) =>
      _call(('putBack', person, [for (final id in photos) id.value].join(',')));
}

class FakeProblemSource implements ProblemSource {
  final files = <String, String>{};
  List<AppExit> exits = [];
  bool isFull = false;

  @override
  Future<PhoneInfo> phone() async => (app: '1.0.0 (1)', system: 'Android 16', phone: 'Google Pixel 8');

  @override
  Future<List<AppExit>> exitsAfter(DateTime time) async => [
    for (final exit in exits)
      if (exit.time.isAfter(time)) exit,
  ];

  @override
  Future<Map<String, String>> readFiles() async => files.isEmpty ? const {} : {...files};

  @override
  Future<void> writeFile(String name, String text) async =>
      isFull ? throw const FileSystemException('No space') : files[name] = text;

  @override
  Future<void> deleteFile(String name) async => files.remove(name);
}

class FakeDevice implements DeviceService {
  DeviceState now = const DeviceState(battery: 80, isCharging: false, isWarm: false, isBackgroundRestricted: false);
  int opened = 0;

  @override
  Future<DeviceState> state() async => now;

  @override
  Future<void> openBatterySettings() async => opened++;
}

class FakeBackground implements BackgroundWork {
  int charging = 0;

  @override
  Future<void> listen({required Future<bool> Function() onCheck, required void Function() onStop}) async {}

  @override
  Future<void> continueWhileCharging() async => charging++;
}

/// A recognition without a phone.
AutoTagger fakeTagger(
  FakePhotos photos,
  AppSettings settings,
  MemorySettings store, {
  FakeRecognizer? recognizer,
  FakeDevice? device,
  FakeBackground? background,
  FakeNotice? notice,
  bool Function()? isBusy,
}) => AutoTagger(
  photos: photos,
  vocabulary: FakeRecognizer.vocabulary,
  recognizer: recognizer ?? FakeRecognizer(),
  device: device ?? FakeDevice(),
  background: background ?? FakeBackground(),
  settings: settings,
  store: store,
  isBusy: isBusy ?? () => false,
  notice: notice == null
      ? null
      : TaggingNotice(
          notice,
          text: () => const TaskNoticeText(channel: 'c', title: 't', cancel: 'x'),
          progressOf: (done, total) => 'scanned',
        ),
);

class FakeNotice implements TaskNotice {
  final calls = <String>[];
  final cancels = StreamController<void>.broadcast();

  @override
  Stream<void> get cancelled => cancels.stream;

  @override
  Future<void> askPermission() async => calls.add('ask');

  @override
  Future<void> show(TaskNoticeText text, {required String progress, required int done, required int total}) async =>
      calls.add('$progress $done/$total');

  @override
  Future<void> hide() async => calls.add('hide');
}

class FakeVideo extends ChangeNotifier implements VideoPlayback {
  final calls = <String>[];

  @override
  Duration length = const Duration(seconds: 65);

  @override
  Duration position = Duration.zero;

  @override
  bool isPlaying = false;

  @override
  bool isEnded = false;

  @override
  bool hasFailed = false;

  @override
  double get aspect => 1;

  void end() {
    isEnded = true;
    notifyListeners();
  }

  void fail() {
    hasFailed = true;
    notifyListeners();
  }

  @override
  Widget buildPicture() => const SizedBox.expand(key: ValueKey('moving picture'));

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');

  final speeds = <double>[];

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);

  @override
  Future<void> seek(Duration position) async {
    this.position = position;
    notifyListeners();
    isEnded = false;
  }

  @override
  Future<void> close() async => calls.add('close');
}
