import 'dart:io';
import 'dart:isolate';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/folder_files.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/photo_files.dart';

/// Where deleted photos are kept (OPS-9). See `docs/recycle-bin.md` for the trials.
///
/// A photo leaves the bin by moving or deleting its file.
abstract interface class RecycleBin {
  /// Whether photos are deleted for good after [binDays] without the app (OPS-18).
  bool get cleansItself;

  /// Puts the photo at [path] below [root] into the bin. The media index knows it as [uri]. Returns its new path
  /// below [root].
  ///
  /// Throws a [FileSystemException] if that failed. The photo is then where it was (OPS-22).
  Future<String> put({required String uri, required String root, required String path});

  /// Called after the file at [path] below [root] left the bin.
  Future<void> tidy(String root, String path);

  /// The files in the bin below [root], if the media index does not list them.
  Future<List<({String path, int size, int modified})>> unlisted(String root);
}

/// The bin of Android 11 and newer.
class SystemRecycleBin implements RecycleBin {
  /// Creates the bin.
  const SystemRecycleBin(this._index);

  final MediaIndex _index;

  @override
  bool get cleansItself => true;

  @override
  Future<String> put({required String uri, required String root, required String path}) async {
    final moved = await _index.trash(uri);
    if (!moved.startsWith('$root/')) throw const FileSystemException('The recycle bin is elsewhere');
    return moved.substring(root.length + 1);
  }

  @override
  Future<void> tidy(String root, String path) async {}

  @override
  Future<List<({String path, int size, int modified})>> unlisted(String root) async => const [];
}

/// A hidden folder on each storage volume, for Android 9 and 10.
class OwnRecycleBin implements RecycleBin {
  /// Creates the bin.
  const OwnRecycleBin({this._now = DateTime.now});

  static final _log = Logger('OwnRecycleBin');

  final DateTime Function() _now;

  @override
  bool get cleansItself => false;

  @override
  Future<String> put({required String uri, required String root, required String path}) async {
    var seconds = _now().millisecondsSinceEpoch ~/ 1000;
    // Two photos of the same name may be deleted in the same second.
    while (await isTaken(p.join(root, ownBinPath(path, seconds)))) {
      seconds++;
    }
    final target = ownBinPath(path, seconds);
    final file = p.join(root, target);
    await createFolderAt(p.dirname(file));
    await setNoMedia(p.join(root, p.posix.dirname(ownBinFolder)), isHidden: true);
    try {
      await movePhotoFile(p.join(root, path), file);
    } on FileSystemException {
      await tidy(root, target);
      rethrow;
    }
    return target;
  }

  @override
  Future<void> tidy(String root, String path) async {
    try {
      for (
        var folder = p.posix.dirname(path);
        p.posix.isWithin(ownBinFolder, folder);
        folder = p.posix.dirname(folder)
      ) {
        if (!await removeIfEmpty(p.join(root, folder))) return;
      }
    } on FileSystemException catch (e) {
      // An empty folder in the bin does no harm.
      _log.warning('A folder of the recycle bin could not be removed: ${e.osError?.message ?? e.message}');
    }
  }

  @override
  Future<List<({String path, int size, int modified})>> unlisted(String root) => Isolate.run(() {
    final bin = Directory(p.join(root, ownBinFolder));
    if (!bin.existsSync()) return const [];
    final found = <({String path, int size, int modified})>[];
    for (final file in bin.listSync(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      final path = p.split(p.relative(file.path, from: root)).join('/');
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file) continue;
      found.add((path: path, size: stat.size, modified: stat.modified.millisecondsSinceEpoch ~/ 1000));
    }
    return found;
  });
}
