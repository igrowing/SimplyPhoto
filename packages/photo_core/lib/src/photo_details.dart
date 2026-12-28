import 'package:photo_core/src/metadata/camera_data.dart';
import 'package:photo_core/src/places/place_list.dart';

/// Technical values of a video (`requirements.md`, 11).
class VideoData {
  /// Creates the data.
  const VideoData({
    this.duration,
    this.bitrate,
    this.frameRate,
    this.container,
    this.video,
    this.audio,
    this.sampleRate,
  });

  /// Length.
  final Duration? duration;

  /// Bits per second.
  final int? bitrate;

  /// Pictures per second.
  final double? frameRate;

  /// Such as `MP4`.
  final String? container;

  /// Compression of the pictures, such as `H.264`.
  final String? video;

  /// Compression of the sound, such as `AAC`.
  final String? audio;

  /// Samples of the sound per second.
  final int? sampleRate;
}

/// Everything the details of one photo show. Unknown values are `null` (`DET-4`).
class PhotoDetails {
  /// Creates the details.
  const PhotoDetails({
    required this.folder,
    required this.name,
    this.size,
    this.width,
    this.height,
    this.taken,
    this.modified,
    this.latitude,
    this.longitude,
    this.place,
    this.address,
    this.title,
    this.description,
    this.tags = const [],
    this.labels = const [],
    this.rating,
    this.camera = const CameraData(),
    this.video,
  });

  /// Folder on its storage volume.
  final String folder;

  /// File name.
  final String name;

  /// Bytes.
  final int? size;

  /// Pixels.
  final int? width;

  /// Pixels.
  final int? height;

  /// Date taken, as a clock at that place showed it.
  final DateTime? taken;

  /// Date modified, in local time.
  final DateTime? modified;

  /// Degrees, north is positive. Known together with [longitude] or not at all.
  final double? latitude;

  /// Degrees, east is positive.
  final double? longitude;

  /// Town, region and country, `null` if none is known (`AUT-19`).
  final PlaceNames? place;

  /// Street and number, `null` until they are looked up.
  final String? address;

  /// Title.
  final String? title;

  /// Description.
  final String? description;

  /// Tags, also `favorite`.
  final List<String> tags;

  /// What was recognized in the photo, in the language of the app (`AUT-1`).
  final List<String> labels;

  /// Stars, 0 to 5.
  final int? rating;

  /// How the photo was taken.
  final CameraData camera;

  /// Technical values of a video, `null` for an image.
  final VideoData? video;
}

/// Name of a compression or container for people, from its MIME type such as `video/avc` (`DET-4`).
String mediaFormatName(String mimeType) {
  final type = mimeType.toLowerCase();
  const names = {
    'video/avc': 'H.264',
    'video/hevc': 'H.265',
    'video/dolby-vision': 'Dolby Vision',
    'video/av01': 'AV1',
    'video/x-vnd.on2.vp8': 'VP8',
    'video/x-vnd.on2.vp9': 'VP9',
    'video/mp4v-es': 'MPEG-4',
    'video/mpeg1': 'MPEG-1',
    'video/3gpp': '3GP',
    'video/3gp': '3GP',
    'video/quicktime': 'MOV',
    'video/x-matroska': 'MKV',
    'video/x-msvideo': 'AVI',
    'video/avi': 'AVI',
    'audio/mp4a-latm': 'AAC',
    'audio/mpeg': 'MP3',
    'audio/mpeg-l2': 'MP2',
    'audio/3gpp': 'AMR',
    'audio/amr-wb': 'AMR-WB',
    'audio/raw': 'PCM',
  };
  return names[type] ?? type.split('/').last.toUpperCase();
}
