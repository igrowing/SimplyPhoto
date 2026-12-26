import 'package:path/path.dart' as p;

final _cameraStandard = RegExp(r'^dcim/[0-9]{3}[a-z0-9_]{5}$');

/// Whether the folder [relativePath], such as `DCIM/Camera`, belongs to the phone's camera (`CAM-2`, `CAM-3`).
///
/// The path is relative to the root of its storage volume. Upper and lower case count as the same.
bool isCameraFolder(String relativePath) {
  final folder = p.posix.normalize(relativePath).toLowerCase();
  return folder == 'dcim/camera' || p.posix.isWithin('dcim/camera', folder) || _cameraStandard.hasMatch(folder);
}
