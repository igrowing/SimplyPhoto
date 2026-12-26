import 'dart:convert';

import 'package:photo_core/src/camera_folders.dart';

/// A folder with photos in the library.
class PhotoFolder {
  /// Creates a folder.
  const PhotoFolder({required this.volume, required this.path, required this.count});

  /// Name of the storage volume, `primary` for the internal storage.
  final String volume;

  /// Path on the volume, such as `DCIM/Camera`. Empty for the volume itself.
  final String path;

  /// Number of photos and videos directly in it.
  final int count;

  /// Identifies the folder. Upper and lower case count as the same.
  String get key => '$volume:$path'.toLowerCase();

  /// Whether the folder is on the internal storage.
  bool get isInternal => volume == 'primary';
}

/// Settings that decide which photos are shown.
class LibraryOptions {
  /// Creates options.
  const LibraryOptions({
    this.showVideos = true,
    this.addedCameraFolders = const {},
    this.removedCameraFolders = const {},
  });

  /// Reads what [encode] wrote. Throws a [FormatException] for anything else.
  factory LibraryOptions.decode(String text) {
    if (jsonDecode(text)
        case {
          'version': 1,
          'showVideos': final bool showVideos,
          'addedCameraFolders': final List<Object?> added,
          'removedCameraFolders': final List<Object?> removed,
        }
        when added.every((key) => key is String) && removed.every((key) => key is String)) {
      return LibraryOptions(
        showVideos: showVideos,
        addedCameraFolders: added.cast<String>().toSet(),
        removedCameraFolders: removed.cast<String>().toSet(),
      );
    }
    throw FormatException('Not library options', text);
  }

  /// Whether videos are shown anywhere (`VID-7`).
  final bool showVideos;

  /// [PhotoFolder.key] of folders the user added to the camera's.
  final Set<String> addedCameraFolders;

  /// [PhotoFolder.key] of folders the user took away from the camera's.
  final Set<String> removedCameraFolders;

  /// Whether the photos of [folder] belong into the Camera tab (`CAM-2` to `CAM-4`).
  bool isInCameraTab(PhotoFolder folder) =>
      addedCameraFolders.contains(folder.key) ||
      isCameraFolder(folder.path) && !removedCameraFolders.contains(folder.key);

  /// Options with [folder] in the Camera tab or not. Only what differs from what was found is kept.
  LibraryOptions withCameraFolder(PhotoFolder folder, {required bool isIncluded}) {
    final isFound = isCameraFolder(folder.path);
    Set<String> change(Set<String> keys, {required bool contains}) =>
        contains ? {...keys, folder.key} : ({...keys}..remove(folder.key));
    return LibraryOptions(
      showVideos: showVideos,
      addedCameraFolders: change(addedCameraFolders, contains: isIncluded && !isFound),
      removedCameraFolders: change(removedCameraFolders, contains: !isIncluded && isFound),
    );
  }

  /// Options with another [showVideos].
  LibraryOptions withVideos({required bool shown}) => LibraryOptions(
    showVideos: shown,
    addedCameraFolders: addedCameraFolders,
    removedCameraFolders: removedCameraFolders,
  );

  /// Text form for the settings.
  String encode() => jsonEncode({
    'version': 1,
    'showVideos': showVideos,
    'addedCameraFolders': addedCameraFolders.toList()..sort(),
    'removedCameraFolders': removedCameraFolders.toList()..sort(),
  });

  @override
  bool operator ==(Object other) => other is LibraryOptions && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}
