import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/serving_files.dart';

/// Folders every Android has. The system creates them again and ignores `.nomedia` in them.
const _standardFolders = {
  'alarms',
  'android',
  'android/media',
  'audiobooks',
  'dcim',
  'documents',
  'download',
  'movies',
  'music',
  'notifications',
  'pictures',
  'podcasts',
  'recordings',
  'ringtones',
};

/// Folders in which Android deletes `.nomedia` again, besides the standard ones. Found by trials.
const _alwaysVisibleFolders = {'dcim/camera', 'dcim/screenshots', 'pictures/screenshots', 'screenshots'};

final _forbiddenInNames = RegExp(r'[\\/:*?"<>|\x00-\x1f\x7f]');

/// Why a command on a folder was not carried out.
enum FolderProblem {
  /// The name is not allowed.
  name,

  /// There is already a file or folder with the name.
  exists,

  /// The system refused.
  failed,
}

/// A command on a folder was not carried out. Nothing has changed.
class FolderException implements Exception {
  /// Creates the exception. The [reason] is for the log and holds no path.
  const FolderException(this.problem, [this.reason = '']);

  /// What went wrong.
  final FolderProblem problem;

  /// Technical reason.
  final String reason;

  @override
  String toString() => 'FolderException: ${problem.name} $reason';
}

/// Whether [name] may be the name of an album's folder (`COL-22`).
///
/// Refused are characters that memory cards do not allow, and names whose photos would never be shown (`LIB-22`).
bool isAllowedFolderName(String name) =>
    name.isNotEmpty &&
    name.trim() == name &&
    !name.endsWith('.') &&
    !_forbiddenInNames.hasMatch(name) &&
    utf8.encode(name).length <= 255 &&
    !isServingFile('$name/photo.jpg');

/// The path of [folder] after the user entered [text]: a new name, or a path below the root of the storage (13.2).
///
/// Throws a [FolderException] if it is not allowed.
String renamedPath(PhotoFolder folder, String text) {
  final trimmed = text.trim();
  if (!trimmed.contains('/')) {
    if (!isAllowedFolderName(trimmed)) throw const FolderException(FolderProblem.name);
    return p.posix.join(p.posix.dirname('/${folder.path}'), trimmed).substring(1);
  }
  final parts = trimmed.split('/').where((part) => part.isNotEmpty).toList();
  final path = parts.join('/');
  final isInside = p.posix.isWithin(folder.path.toLowerCase(), path.toLowerCase());
  if (parts.isEmpty || isInside || !parts.every(isAllowedFolderName) || isServingFile('$path/photo.jpg')) {
    throw const FolderException(FolderProblem.name);
  }
  return path;
}

/// The place of [folder] inside [parent], called [name] there or as before (`OPS-25`).
///
/// Throws a [FolderException] if [parent] is the folder itself or lies in it.
PhotoFolder folderInside(PhotoFolder parent, PhotoFolder folder, {String? name}) {
  if (folder.path.isEmpty || isFolderIn(parent, folder)) throw const FolderException(FolderProblem.name);
  return PhotoFolder(
    volume: parent.volume,
    path: p.posix.join(parent.path, name ?? p.posix.basename(folder.path)),
    count: folder.count,
  );
}

/// Whether the folder can get another name. The root of a storage and the system's own folders cannot.
bool canRenameFolder(PhotoFolder folder) =>
    folder.path.isNotEmpty && !_standardFolders.contains(folder.path.toLowerCase());

/// Whether `.nomedia` hides the folder from all apps (`COL-23`). See `docs/hiding.md` for the trials.
bool canHideFromAllApps(PhotoFolder folder) =>
    canRenameFolder(folder) && !_alwaysVisibleFolders.contains(folder.path.toLowerCase());

/// Whether [folder] is [parent] or lies below it.
bool isFolderIn(PhotoFolder folder, PhotoFolder parent) =>
    folder.key == parent.key ||
    folder.volume.toLowerCase() == parent.volume.toLowerCase() &&
        p.posix.isWithin(parent.path.toLowerCase(), folder.path.toLowerCase());

/// [folder] after [from] became [to]. A folder elsewhere stays the same.
PhotoFolder movedFolder(PhotoFolder folder, {required PhotoFolder from, required PhotoFolder to}) =>
    isFolderIn(folder, from)
    ? PhotoFolder(volume: to.volume, path: to.path + folder.path.substring(from.path.length), count: folder.count)
    : folder;
