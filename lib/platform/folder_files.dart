import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('FolderFiles');

/// Name of the file that makes Android leave a folder out of its media index.
const noMediaName = '.nomedia';

/// Whether there is a folder at [path].
Future<bool> isFolder(String path) => Directory(path).exists();

/// The names of the files directly in the folder [path]. Empty if it cannot be read.
Future<List<String>> filesIn(String path) async {
  try {
    return [
      await for (final file in Directory(path).list(followLinks: false))
        if (file is File) p.basename(file.path),
    ];
  } on FileSystemException catch (e, s) {
    // The system may still know the files, and is asked anyway.
    _log.info('A folder could not be read: ${e.osError?.message ?? e.message}', e, s);
    return const [];
  }
}

/// Whether there is anything at [path].
Future<bool> isTaken(String path) async => await FileSystemEntity.type(path) != FileSystemEntityType.notFound;

/// Creates the folder [path] and the missing ones above it.
Future<void> createFolderAt(String path) => Directory(path).create(recursive: true);

/// Moves the folder [from] to [to] on the same storage volume. The folder above [to] is created if it is missing.
///
/// The caller makes sure that nothing is at [to]. A name that differs in case only is allowed.
Future<void> moveFolder(String from, String to) async {
  await Directory(p.dirname(to)).create(recursive: true);
  await Directory(from).rename(to);
}

/// Removes the folder [path] if it is empty. Returns whether it was.
Future<bool> removeIfEmpty(String path) async {
  final folder = Directory(path);
  if (!folder.existsSync()) return true;
  if (!await folder.list(followLinks: false).isEmpty) return false;
  // Not recursive: if something appears in this moment, the system refuses.
  await folder.delete();
  return true;
}

/// Creates or removes the empty file that hides [folder] from all apps. An existing one is not changed.
Future<void> setNoMedia(String folder, {required bool isHidden}) async {
  final file = File(p.join(folder, noMediaName));
  if (isHidden) {
    await file.create();
  } else if (file.existsSync()) {
    await file.delete();
  }
}

/// Gives the file [from] the name [to]. The caller makes sure that nothing is at [to].
Future<void> renameFile(String from, String to) => File(from).rename(to);

/// Deletes the file at [path], if it is there.
Future<void> deleteFile(String path) async {
  final file = File(path);
  if (file.existsSync()) await file.delete();
}
