import 'dart:convert';

import 'package:photo_core/src/albums.dart';
import 'package:photo_core/src/camera_folders.dart';
import 'package:photo_core/src/folder_rules.dart';
import 'package:photo_core/src/messengers.dart';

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
    this.hiddenFolders = const [],
    this.hiddenMessengers = const {},
    this.mimeTypes = const [],
  });

  /// Reads what [encode] wrote. Throws a [FormatException] for anything else.
  factory LibraryOptions.decode(String text) {
    Never refuse() => throw FormatException('Not library options', text);
    Set<String> strings(List<Object?> list) => {for (final item in list) item is String ? item : refuse()};
    if (jsonDecode(text)
        case {
              'version': final int version && (1 || 2),
              'showVideos': final bool showVideos,
              'addedCameraFolders': final List<Object?> added,
              'removedCameraFolders': final List<Object?> removed,
            } &&
            final Map<String, Object?> all) {
      final options = LibraryOptions(
        showVideos: showVideos,
        addedCameraFolders: strings(added),
        removedCameraFolders: strings(removed),
      );
      // Version 1 did not know hidden albums.
      if (version == 1) return options;
      if (all case {'hiddenFolders': final List<Object?> folders, 'hiddenMessengers': final List<Object?> messengers}) {
        return options._with(
          hiddenFolders: [
            for (final folder in folders)
              switch (folder) {
                [final String volume, final String path] => PhotoFolder(volume: volume, path: path, count: 0),
                _ => refuse(),
              },
          ],
          hiddenMessengers: {for (final name in strings(messengers)) Messenger.values.asNameMap()[name] ?? refuse()},
        );
      }
    }
    refuse();
  }

  /// Whether videos are shown anywhere (`VID-7`).
  final bool showVideos;

  /// [PhotoFolder.key] of folders the user added to the camera's.
  final Set<String> addedCameraFolders;

  /// [PhotoFolder.key] of folders the user took away from the camera's.
  final Set<String> removedCameraFolders;

  /// Folders the user hides in this app (`COL-13`), without their subfolders.
  final List<PhotoFolder> hiddenFolders;

  /// Messengers whose album the user hides, with all its folders.
  final Set<Messenger> hiddenMessengers;

  /// Only photos of these types, such as `image/*`, or all if it is empty. Asked for by another app (`GAL-33`), and never
  /// stored.
  final List<String> mimeTypes;

  LibraryOptions _with({
    bool? showVideos,
    Set<String>? addedCameraFolders,
    Set<String>? removedCameraFolders,
    List<PhotoFolder>? hiddenFolders,
    Set<Messenger>? hiddenMessengers,
    List<String>? mimeTypes,
  }) => LibraryOptions(
    showVideos: showVideos ?? this.showVideos,
    addedCameraFolders: addedCameraFolders ?? this.addedCameraFolders,
    removedCameraFolders: removedCameraFolders ?? this.removedCameraFolders,
    hiddenFolders: hiddenFolders ?? this.hiddenFolders,
    hiddenMessengers: hiddenMessengers ?? this.hiddenMessengers,
    mimeTypes: mimeTypes ?? this.mimeTypes,
  );

  /// Whether the user hides any album.
  bool get hidesAlbums => hiddenFolders.isNotEmpty || hiddenMessengers.isNotEmpty;

  /// Whether no function may show the photos in [folder] (`COL-13`, `LIB-21`).
  bool isHidden(PhotoFolder folder) =>
      hiddenFolders.any((hidden) => hidden.key == folder.key) ||
      hiddenMessengers.isNotEmpty && hiddenMessengers.contains(messengerOf(folder.path));

  /// Options with the album [id] hidden or not. Only folders and messengers can be
  /// hidden with their photos (`COL-14`).
  LibraryOptions withHidden(AlbumId id, {required bool isHidden}) {
    switch (id) {
      case FixedAlbumId() || SavedAlbumId() || PersonAlbumId():
        throw ArgumentError.value(id.key, 'id', 'cannot be hidden');
      case MessengerAlbumId(:final messenger):
        return _with(
          hiddenMessengers: isHidden ? {...hiddenMessengers, messenger} : ({...hiddenMessengers}..remove(messenger)),
        );
      case FolderAlbumId(:final folder):
        return _with(
          hiddenFolders: [
            for (final other in hiddenFolders)
              if (other.key != folder.key) other,
            if (isHidden) folder,
          ],
        );
    }
  }

  /// Options after the folder [from] became [to]. Its subfolders moved with it.
  LibraryOptions renamed(PhotoFolder from, PhotoFolder to) {
    Set<String> moved(Set<String> keys) => {
      for (final key in keys)
        key == from.key || key.startsWith('${from.key}/') ? to.key + key.substring(from.key.length) : key,
    };
    return _with(
      addedCameraFolders: moved(addedCameraFolders),
      removedCameraFolders: moved(removedCameraFolders),
      hiddenFolders: [for (final folder in hiddenFolders) movedFolder(folder, from: from, to: to)],
    );
  }

  /// Whether the photos of [folder] belong into the Camera tab (`CAM-2` to `CAM-4`).
  bool isInCameraTab(PhotoFolder folder) =>
      addedCameraFolders.contains(folder.key) ||
      isCameraFolder(folder.path) && !removedCameraFolders.contains(folder.key);

  /// Options with [folder] in the Camera tab or not. Only what differs from what was found is kept.
  LibraryOptions withCameraFolder(PhotoFolder folder, {required bool isIncluded}) {
    final isFound = isCameraFolder(folder.path);
    Set<String> change(Set<String> keys, {required bool contains}) =>
        contains ? {...keys, folder.key} : ({...keys}..remove(folder.key));
    return _with(
      addedCameraFolders: change(addedCameraFolders, contains: isIncluded && !isFound),
      removedCameraFolders: change(removedCameraFolders, contains: !isIncluded && isFound),
    );
  }

  /// Options with another [showVideos].
  LibraryOptions withVideos({required bool shown}) => _with(showVideos: shown);

  /// Options with other [mimeTypes].
  LibraryOptions withTypes(List<String> mimeTypes) => _with(mimeTypes: mimeTypes);

  /// Text form for the settings.
  String encode() => jsonEncode({
    'version': 2,
    'showVideos': showVideos,
    'addedCameraFolders': addedCameraFolders.toList()..sort(),
    'removedCameraFolders': removedCameraFolders.toList()..sort(),
    'hiddenFolders': [
      for (final folder in hiddenFolders) [folder.volume, folder.path],
    ],
    'hiddenMessengers': [for (final messenger in hiddenMessengers) messenger.name],
  });

  @override
  bool operator ==(Object other) =>
      other is LibraryOptions && other.encode() == encode() && other.mimeTypes.join(' ') == mimeTypes.join(' ');

  @override
  int get hashCode => encode().hashCode;
}
