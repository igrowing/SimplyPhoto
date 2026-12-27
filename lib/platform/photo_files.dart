import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/folder_files.dart';

/// The rename goes to another storage volume.
const _otherVolume = {18, 17};

/// Path of the unfinished copy that becomes [path]. The dot keeps the system from listing it (LIB-22).
String unfinishedCopyOf(String path) => p.join(p.dirname(path), '.${p.basename(path)}.tmp');

/// Copies the photo [from] to [to], away from the UI isolate, and keeps its date (OPS-4).
///
/// The new file appears complete or not at all. Throws a [FileSystemException], also if something is at [to].
Future<void> copyPhotoFile(String from, String to) => Isolate.run(() => _copy(from, to));

/// Moves the photo [from] to [to], also to another storage volume. The original is deleted only after the copy was
/// read back (OPS-5).
///
/// Throws a [FileSystemException], also if something is at [to]. The original is then still there.
Future<void> movePhotoFile(String from, String to) => Isolate.run(() {
  // Another case of the same name is the same file.
  if (from.toLowerCase() != to.toLowerCase()) _refuseTaken(to);
  try {
    File(from).renameSync(to);
  } on FileSystemException catch (e) {
    if (!_otherVolume.contains(e.osError?.errorCode)) rethrow;
    _copy(from, to);
    File(from).deleteSync();
  }
});

void _refuseTaken(String path) {
  if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
    throw const FileSystemException('The name is taken');
  }
}

void _copy(String from, String to) {
  _refuseTaken(to);
  final (source, copy) = (File(from), File(unfinishedCopyOf(to)));
  try {
    final before = source.statSync();
    source.copySync(copy.path);
    copy.openSync(mode: FileMode.append)
      ..flushSync()
      ..closeSync();
    if (!_isSame(source, copy)) throw const FileSystemException('The copy differs from the original');
    try {
      copy.setLastModifiedSync(before.modified);
    } on FileSystemException catch (e) {
      // Some memory cards refuse that. It does not make the photo worse.
      Logger('PhotoFiles').warning('The date of a file could not be kept: ${e.osError?.message ?? e.message}');
    }
    _refuseTaken(to);
    copy.renameSync(to);
  } finally {
    // It is there only if something went wrong.
    if (copy.existsSync()) copy.deleteSync();
  }
}

/// Which of [paths] below [root] are not there. Empty if [root] is not there either, as then nothing is known.
Future<Set<String>> missingFiles(String root, List<String> paths) => Isolate.run(() {
  if (paths.isEmpty || !Directory(root).existsSync()) return const {};
  return {
    for (final path in paths)
      if (FileSystemEntity.typeSync(p.join(root, path)) == FileSystemEntityType.notFound) path,
  };
});

/// Whether two files hold the same bytes.
Future<bool> isSameFile(String first, String second) => Isolate.run(() => _isSame(File(first), File(second)));

bool _isSame(File first, File second) {
  const blockSize = 1024 * 1024;
  final (a, b) = (first.openSync(), second.openSync());
  try {
    if (a.lengthSync() != b.lengthSync()) return false;
    final (one, other) = (Uint8List(blockSize), Uint8List(blockSize));
    while (true) {
      final count = a.readIntoSync(one);
      if (count == 0) return true;
      for (var read = 0; read < count;) {
        final more = b.readIntoSync(other, read, count);
        if (more == 0) return false;
        read += more;
      }
      for (var i = 0; i < count; i++) {
        if (one[i] != other[i]) return false;
      }
    }
  } finally {
    a.closeSync();
    b.closeSync();
  }
}

/// All folders below [root] that can hold photos, as paths relative to it, and whether each has a `.nomedia` (FOL-8).
///
/// Folders that serve the system or cannot be read are left out.
Future<List<({String path, bool hasNoMedia})>> foldersBelow(String root) => Isolate.run(() {
  final found = <({String path, bool hasNoMedia})>[];
  void read(Directory folder, String path) {
    final List<FileSystemEntity> content;
    try {
      content = folder.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    found.add((path: path, hasNoMedia: content.any((entry) => p.basename(entry.path).toLowerCase() == noMediaName)));
    for (final entry in content) {
      if (entry is! Directory) continue;
      final name = p.basename(entry.path);
      final below = path.isEmpty ? name : '$path/$name';
      if (!isServingFile('$below/photo.jpg')) read(entry, below);
    }
  }

  read(Directory(root), '');
  return found;
});

/// Whether a `.nomedia` in the folder [path] or above it, up to [root], hides it from all apps.
Future<bool> isInNoMedia(String root, String path) async {
  for (var folder = path; ; folder = p.posix.dirname(folder)) {
    final isRoot = folder.isEmpty || folder == '.';
    if (await isTaken(p.posix.join(root, isRoot ? '' : folder, noMediaName))) return true;
    if (isRoot) return false;
  }
}
