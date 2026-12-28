import 'package:photo_core/src/file_names.dart';
import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/photo.dart';
import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/requests/geo_link.dart';

/// A file or folder named by another app, as the platform describes it. It need not be in the library.
class ForeignFile {
  /// Creates the description.
  const ForeignFile({
    required this.uri,
    required this.name,
    this.mimeType,
    this.size,
    this.volume,
    this.path,
    this.isFolder = false,
    this.isReadable = true,
    this.playsAvi = true,
  });

  /// Address in the form of the platform.
  final String uri;

  /// Its name for the user, empty if the other app gives none.
  final String name;

  /// Such as `image/jpeg`, `null` if it is not known.
  final String? mimeType;

  /// Bytes.
  final int? size;

  /// The storage it is on, `null` if it is not in the shared storage of the phone.
  final String? volume;

  /// Its path on [volume].
  final String? path;

  /// Whether it is a folder.
  final bool isFolder;

  /// Whether it can be opened now.
  final bool isReadable;

  /// Whether this phone plays AVI videos (`LIB-24`).
  final bool playsAvi;

  /// Whether it is a photo or a video, `null` if neither.
  PhotoKind? get kind => switch (mimeType?.split('/').first.toLowerCase()) {
    _ when isLeftOut(name, mimeType, playsAvi: playsAvi) => null,
    'image' => PhotoKind.image,
    'video' => PhotoKind.video,
    // Some apps do not know what they hand over.
    _ => kindOfFile(name),
  };

  /// The folder it is in, or the folder it is. `null` if it is not in the shared storage.
  PhotoFolder? get folder {
    final (volume, path) = (this.volume, this.path);
    if (volume == null || path == null) return null;
    final end = path.lastIndexOf('/');
    return PhotoFolder(volume: volume, path: isFolder ? path : (end < 0 ? '' : path.substring(0, end)), count: 0);
  }
}

/// What the other app wants, before it is checked.
enum RequestAction {
  /// Show something.
  view,

  /// Change something.
  edit,

  /// Let the user choose something.
  pick,
}

/// Something another app asks for (25.1).
sealed class AppRequest {
  const AppRequest();

  /// Checks what the platform received (`EXT-2`).
  ///
  /// [link] is what the request points to. [file] describes it if it is a file. [mimeTypes] are the wanted ones, for
  /// [RequestAction.pick].
  factory AppRequest.read(
    RequestAction action, {
    String? link,
    ForeignFile? file,
    List<String> mimeTypes = const [],
    bool isMultiple = false,
  }) {
    final isPosition = link != null && link.trim().toLowerCase().startsWith('geo:');
    if (action == RequestAction.pick) {
      if (!isPosition) return PickPhotos(mimeTypes: photoTypes(mimeTypes), isMultiple: isMultiple);
      return PickPosition(switch (GeoLink.parse(link)) {
        final GeoPosition position when position.latitude != 0 || position.longitude != 0 => position,
        _ => null,
      });
    }
    if (isPosition) {
      final place = GeoLink.parse(link);
      return place == null || action == RequestAction.edit ? const RefusedRequest() : ViewPlace(place);
    }
    if (file == null) return const RefusedRequest();
    if (action == RequestAction.view) {
      if (file.path case final path? when !file.isReadable && _isPattern(path)) return OpenFolder(pattern: '/$path');
      if (file.isFolder) {
        final folder = file.folder;
        return folder == null ? const RefusedRequest() : OpenFolder(pattern: pathCondition(folder));
      }
    }
    if (!file.isReadable) return MissingFile(file.name);
    if (action == RequestAction.view && file.name.toLowerCase().endsWith(savedAlbumExtension)) return OpenAlbum(file);
    final kind = file.kind;
    if (kind == null) return RefusedRequest(file.name);
    return action == RequestAction.edit ? EditPhoto(file) : ViewPhoto(file, kind);
  }

  static bool _isPattern(String path) => path.contains('%') || path.contains('*');
}

final _photoType = RegExp(r'^(?:image|video)/(?:\*|[a-z0-9][a-z0-9.+-]*)$');

/// Those of [types] that a photo can have, such as `image/*`. Empty if every photo will do.
List<String> photoTypes(List<String> types) {
  final wanted = {for (final type in types) type.trim().toLowerCase()};
  if (wanted.contains('*/*')) return const [];
  // The system's names for "one of its images" and "its images".
  const listed = {
    'vnd.android.cursor.item/image': 'image/*',
    'vnd.android.cursor.dir/image': 'image/*',
    'vnd.android.cursor.item/video': 'video/*',
    'vnd.android.cursor.dir/video': 'video/*',
  };
  return {
    for (final type in wanted)
      if (listed[type] ?? type case final known when _photoType.hasMatch(known)) known,
  }.toList();
}

/// Show a photo with the others of its folder (`VIE-22`).
final class ViewPhoto extends AppRequest {
  /// Creates the request.
  const ViewPhoto(this.file, this.kind);

  /// Which one.
  final ForeignFile file;

  /// Image or video.
  final PhotoKind kind;
}

/// Show the photos of a folder, or those whose path fits (`VIE-24`).
final class OpenFolder extends AppRequest {
  /// Creates the request.
  OpenFolder({required String pattern}) : pattern = pattern.replaceAll('*', '%');

  /// A path condition of a filter (14.1).
  final String pattern;
}

/// Change the properties of a photo (15.1).
final class EditPhoto extends AppRequest {
  /// Creates the request.
  const EditPhoto(this.file);

  /// Which one.
  final ForeignFile file;
}

/// Show the photos of an album file (`ALB-6`).
final class OpenAlbum extends AppRequest {
  /// Creates the request.
  const OpenAlbum(this.file);

  /// The file.
  final ForeignFile file;
}

/// Show a place on the map (`MAP-27`).
final class ViewPlace extends AppRequest {
  /// Creates the request.
  const ViewPlace(this.place);

  /// Where.
  final GeoLink place;
}

/// Let the user choose photos for the other app (`GAL-33`).
final class PickPhotos extends AppRequest {
  /// Creates the request.
  const PickPhotos({this.mimeTypes = const [], this.isMultiple = false});

  /// Only photos of these types, such as `image/*`. All if it is empty.
  final List<String> mimeTypes;

  /// Whether several may be chosen.
  final bool isMultiple;
}

/// Let the user choose a position for the other app (`GAL-34`).
final class PickPosition extends AppRequest {
  /// Creates the request.
  const PickPosition(this.start);

  /// The position known until now.
  final GeoPosition? start;
}

/// The photo cannot be found or opened (`VIE-25`).
final class MissingFile extends AppRequest {
  /// Creates the answer.
  const MissingFile(this.name);

  /// Its name.
  final String name;
}

/// Nothing the app can do (`EXT-2`).
final class RefusedRequest extends AppRequest {
  /// Creates the answer.
  const RefusedRequest([this.name = '']);

  /// Name of the file, if there is one.
  final String name;
}
