import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

/// One photo or video as the system media index knows it.
class MediaRow {
  /// Creates a row.
  const MediaRow({
    required this.mediaId,
    required this.volume,
    required this.path,
    required this.isVideo,
    required this.mimeType,
    required this.size,
    required this.width,
    required this.height,
    required this.modified,
    required this.taken,
    required this.duration,
  });

  /// Reads the list the platform sends.
  factory MediaRow.fromList(List<Object?> row) {
    if (row case [
      final int mediaId,
      final String volume,
      final String path,
      final bool isVideo,
      final String? mimeType,
      final int? size,
      final int? width,
      final int? height,
      final int? modified,
      final int? taken,
      final int? duration,
    ]) {
      return MediaRow(
        mediaId: mediaId,
        volume: volume,
        path: path,
        isVideo: isVideo,
        mimeType: mimeType,
        size: size,
        width: width,
        height: height,
        modified: modified,
        taken: taken,
        duration: duration,
      );
    }
    throw const FormatException('Unexpected row of the media index');
  }

  /// Id in the system media index.
  final int mediaId;

  /// Name of the storage volume.
  final String volume;

  /// Path below the root of [volume], separated by `/`.
  final String path;

  /// Whether it is a video.
  final bool isVideo;

  /// Such as `image/jpeg`.
  final String? mimeType;

  /// File size in bytes.
  final int? size;

  /// Pixels.
  final int? width;

  /// Pixels.
  final int? height;

  /// Modification time in seconds since 1970, UTC.
  final int? modified;

  /// Date taken in milliseconds since 1970, UTC.
  final int? taken;

  /// Length of a video in milliseconds.
  final int? duration;
}

/// The system media index.
abstract interface class MediaIndex {
  /// Fires when other apps or this one changed photos.
  Stream<void> get changes;

  /// Changes whenever the content of the index does. `null` if the system cannot tell.
  Future<String?> version();

  /// Root folder of each storage volume.
  Future<Map<String, String>> volumes();

  /// All photos and videos, the last modified first, in groups of [pageSize].
  Stream<List<MediaRow>> read({required int pageSize});

  /// An encoded preview. Throws a [PlatformException] if there is none.
  Future<Uint8List> preview(int mediaId, {required bool isVideo, required int size});

  /// Address of a photo for the functions below, the video player and other apps.
  String uriOf(int mediaId, {required bool isVideo});

  /// The upright photo, reduced to [maxWidth] x [maxHeight] pixels. Throws a [PlatformException] if there is none.
  Future<Uint8List> screenImage(String uri, {required int maxWidth, required int maxHeight});

  /// A part of the upright photo with about [maxPixels] on its longer side, `null` if the format does not allow it.
  Future<Uint8List?> imagePart(String uri, PhotoPart part, {required int maxPixels});

  /// The whole file if it is an animation, otherwise `null`.
  Future<Uint8List?> animation(String uri);

  /// Technical values of a video.
  Future<VideoData> videoData(String uri);

  /// The files whose name ends with [extension]: storage volume, path on it, and modification time in seconds.
  Future<List<({String volume, String path, int modified})>> filesNamed(String extension);

  /// Makes the system look at folders again. What it knows below [gone] is forgotten, if the files are not there.
  Future<void> scan({List<String> changed, List<String> gone});
}

/// [MediaIndex] of Android, the MediaStore.
class AndroidMediaIndex implements MediaIndex {
  static const _channel = MethodChannel('simplyphoto/media');
  static const _events = EventChannel('simplyphoto/media_changes');

  @override
  late final Stream<void> changes = _events.receiveBroadcastStream();

  @override
  Future<String?> version() => _channel.invokeMethod<String>('version');

  @override
  Future<Map<String, String>> volumes() async =>
      await _channel.invokeMapMethod<String, String>('volumes') ?? (throw const FormatException('No volumes'));

  @override
  Stream<List<MediaRow>> read({required int pageSize}) async* {
    await _channel.invokeMethod<void>('open');
    try {
      while (true) {
        final rows = await _channel.invokeListMethod<List<Object?>>('next', {'count': pageSize});
        if (rows == null || rows.isEmpty) return;
        yield [for (final row in rows) MediaRow.fromList(row)];
      }
    } finally {
      await _channel.invokeMethod<void>('close');
    }
  }

  @override
  Future<Uint8List> preview(int mediaId, {required bool isVideo, required int size}) async =>
      await _channel.invokeMethod<Uint8List>('preview', {'id': mediaId, 'video': isVideo, 'size': size}) ??
      (throw PlatformException(code: 'empty'));

  @override
  String uriOf(int mediaId, {required bool isVideo}) =>
      'content://media/external/${isVideo ? 'video' : 'images'}/media/$mediaId';

  @override
  Future<Uint8List> screenImage(String uri, {required int maxWidth, required int maxHeight}) async =>
      await _channel.invokeMethod<Uint8List>('screenImage', {
        'uri': uri,
        'maxWidth': maxWidth,
        'maxHeight': maxHeight,
      }) ??
      (throw PlatformException(code: 'empty'));

  @override
  Future<Uint8List?> imagePart(String uri, PhotoPart part, {required int maxPixels}) =>
      _channel.invokeMethod<Uint8List>('imagePart', {
        'uri': uri,
        'part': [part.left, part.top, part.right, part.bottom],
        'maxPixels': maxPixels,
      });

  @override
  Future<Uint8List?> animation(String uri) => _channel.invokeMethod<Uint8List>('animation', {'uri': uri});

  @override
  Future<List<({String volume, String path, int modified})>> filesNamed(String extension) async => [
    for (final row
        in await _channel.invokeListMethod<List<Object?>>('files', {'extension': extension}) ?? const <List<Object?>>[])
      if (row case [final String volume, final String path, final int modified])
        (volume: volume, path: path, modified: modified)
      else
        throw FormatException('Not a file', row.length),
  ];

  @override
  Future<void> scan({List<String> changed = const [], List<String> gone = const []}) =>
      _channel.invokeMethod('scan', {'changed': changed, 'gone': gone});

  @override
  Future<VideoData> videoData(String uri) async {
    final found = await _channel.invokeMapMethod<String, Object?>('videoData', {'uri': uri}) ?? const {};
    int? positive(String key) => switch (found[key]) {
      final int value when value > 0 => value,
      _ => null,
    };
    String? format(String key) => switch (found[key]) {
      final String type => mediaFormatName(type),
      _ => null,
    };
    final (milliseconds, frames) = (positive('duration'), positive('frames'));
    return VideoData(
      duration: milliseconds == null ? null : Duration(milliseconds: milliseconds),
      bitrate: positive('bitrate'),
      frameRate:
          positive('frameRate')?.toDouble() ??
          (frames == null || milliseconds == null ? null : frames * 1000 / milliseconds),
      container: format('container'),
      video: format('video'),
      audio: format('audio'),
      sampleRate: positive('sampleRate'),
    );
  }
}

/// Folder for the library, which the system keeps out of its backups (NFR-13).
Future<String> libraryFolder() async =>
    await AndroidMediaIndex._channel.invokeMethod<String>('libraryFolder') ??
    (throw const FormatException('No folder for the library'));

/// The colour the system derives from the wallpaper, or `null` before Android 12 (LOK-1).
Future<int?> systemAccentColor() => AndroidMediaIndex._channel.invokeMethod<int>('accent');
