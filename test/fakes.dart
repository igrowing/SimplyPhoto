import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/video_playback.dart';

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
  Object? failure;
  Map<String, String> roots = {'primary': '/root'};
  final changed = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => changed.stream;

  @override
  Future<String?> version() async => currentVersion;

  @override
  Future<Map<String, String>> volumes() async => roots;

  @override
  Stream<List<MediaRow>> read({required int pageSize}) async* {
    reads++;
    for (var i = 0; i < rows.length; i += pageSize) {
      yield rows.sublist(i, i + pageSize > rows.length ? rows.length : i + pageSize);
      if (failure case final failure?) throw failure;
    }
  }

  @override
  Future<Uint8List> preview(int mediaId, {required bool isVideo, required int size}) =>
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

  final scans = <String>[];
  void Function()? onScan;

  @override
  Future<void> scan({List<String> changed = const [], List<String> gone = const []}) async {
    scans.add('changed $changed gone $gone');
    onScan?.call();
  }
}

MediaRow mediaRow(
  int id,
  String path, {
  int? modified = 1000,
  int? taken,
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
);

/// The content of a folder with numbered photos, the newest at [time].
FolderContent folderContent(String path, {int images = 0, int videos = 0, int time = 1000, int bytes = 1000}) {
  CoverPhoto photo(int id, PhotoKind kind) =>
      CoverPhoto(PhotoEntry(id: PhotoId(id), kind: kind, modified: 1, duration: null), time);
  return FolderContent(
    folder: PhotoFolder(volume: 'primary', path: path, count: images + videos),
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
  Future<Uint8List?> animation(PhotoId id) async => null;

  @override
  Future<PhotoDetails?> details(PhotoId id) async => PhotoDetails(folder: 'DCIM/Camera', name: '${id.value}.jpg');

  @override
  Future<PhotoAddress> address(PhotoId id) async => PhotoAddress(uri: 'test://${id.value}', mimeType: 'image/jpeg');

  List<FolderContent> contents = [];
  List<PhotoFolder> hidden = [];

  /// Folders that exist without photos.
  final emptyFolders = <String>{};
  final sources = <PhotoSource>[];
  final commands = <String>[];

  /// Thrown by the next commands on folders.
  FolderException? refusal;
  Set<String> shownAddresses = {};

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
  Future<bool> folderExists(PhotoFolder folder) async => emptyFolders.contains(folder.key);

  @override
  Future<PhotoFolder> createFolder(String name) async {
    _command('create $name');
    final folder = PhotoFolder(volume: 'primary', path: 'Pictures/$name', count: 0);
    emptyFolders.add(folder.key);
    return folder;
  }

  @override
  Future<PhotoFolder> renameFolder(PhotoFolder folder, String text) async {
    _command('rename ${folder.path} to $text');
    return PhotoFolder(volume: folder.volume, path: renamedPath(folder, text), count: folder.count);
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
  Future<List<PhotoFolder>> folders() async => const [
    PhotoFolder(volume: 'primary', path: 'Pictures', count: 9),
    PhotoFolder(volume: 'primary', path: 'DCIM/Camera', count: 1),
  ];

  @override
  Future<void> rebuild() {
    rebuilds++;
    return rebuilt.future;
  }

  @override
  bool isReading = false;

  @override
  Stream<void> get changes => changed.stream;

  @override
  Future<PhotoList> photos(PhotoSource source, SortOrder order) async {
    orders.add(order);
    sources.add(source);
    return PhotoList(
      ids: Int64List.fromList(ids),
      kinds: Uint8List.fromList([for (final id in ids) videos.contains(id) ? 1 : 0]),
      modified: Int64List(ids.length),
      durations: Int64List(ids.length)..fillRange(0, ids.length > 1 ? 1 : 0, 65000),
    );
  }

  @override
  Future<SortValue?> sortValue(PhotoId id, SortField field) async => value;

  @override
  Future<Uint8List> preview(PhotoId id, int size) async =>
      unreadable.contains(id.value) ? throw const PhotoUnavailable('test') : onePixel;
}

class FakeActions implements PhotoActions {
  final calls = <String>[];
  bool hasEditor = true;
  PhotoPart? wallpaper;

  @override
  Future<void> share(PhotoAddress photo) async => calls.add('share ${photo.uri}');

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

  @override
  Future<void> seek(Duration position) async {
    this.position = position;
    notifyListeners();
  }

  @override
  Future<void> close() async => calls.add('close');
}
