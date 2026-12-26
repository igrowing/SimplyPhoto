import 'package:path/path.dart' as p;

const _servingFolders = {'thumbnails', 'thumbs', 'lost.dir'};

/// Whether [relativePath] serves the system or an app and is therefore never shown, counted or read
/// (`LIB-22`).
///
/// The path is relative to the root of its storage volume and separated by `/`, such as
/// `DCIM/Camera/a.jpg`. Upper and lower case count as the same, as on Android's shared storage.
bool isServingFile(String relativePath) {
  if (relativePath.isEmpty || p.posix.isAbsolute(relativePath)) {
    throw ArgumentError.value(relativePath, 'relativePath', 'must be relative to the storage root and not empty');
  }
  final parts = p.posix.split(p.posix.normalize(relativePath).toLowerCase());
  final folders = parts.take(parts.length - 1);
  return parts.any((part) => part.startsWith('.')) ||
      folders.any(_servingFolders.contains) ||
      (parts.length > 2 && parts[0] == 'android' && (parts[1] == 'data' || parts[1] == 'obb'));
}
