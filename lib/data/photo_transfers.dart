import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/people_store.dart';
import 'package:simplyphoto/platform/folder_files.dart';
import 'package:simplyphoto/platform/photo_files.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:sqlite_async/sqlite_async.dart';

/// Where a file is or will be.
class Place {
  /// Creates it.
  const Place(this.volume, this.root, this.path);

  /// Name of the storage volume.
  final String volume;

  /// Its root folder.
  final String root;

  /// Path below [root].
  final String path;

  /// Folder below [root], empty for the root itself.
  String get folder => p.posix.dirname(path) == '.' ? '' : p.posix.dirname(path);

  /// The full path.
  String get file => p.posix.join(root, path);
}

/// Copies and moves single files together with their rows in the library (OPS-7).
///
/// Before each file is touched, the library notes what is about to happen. If the app is killed in between,
/// [finishInterrupted] puts file and row in step again: every photo then exists exactly once and complete.
class PhotoTransfers {
  /// Creates it.
  const PhotoTransfers(this._db, this._bin);

  static final _log = Logger('PhotoTransfers');
  static const _noteKey = 'files.transfer';
  static const _copied =
      'kind, mime_type, size, width, height, duration, modified, index_taken, taken, latitude, longitude, rating, '
      'metadata_read, seen, title, description, known, taken_entered, marks, town, address, '
      'labels, label_state, face_state, motion';

  final SqliteDatabase _db;
  final RecycleBin _bin;

  /// Copies the photo [id]. The copy has all that is known of the photo. With [missingSince] it is not shown.
  Future<void> copy(int id, Place from, Place to, {required int? missingSince}) =>
      _noted(id, from, to, isCopy: true, missingSince: missingSince, () async {
        await copyPhotoFile(from.file, to.file);
        await _db.writeTransaction((tx) => _insertCopy(tx, id, to, missingSince));
      });

  /// Moves the photo [id], which keeps its row. With [missingSince] it is not shown any more.
  Future<void> move(int id, Place from, Place to, {required int? missingSince}) =>
      _noted(id, from, to, isCopy: false, missingSince: missingSince, () async {
        await movePhotoFile(from.file, to.file);
        await _db.writeTransaction((tx) => _follow(tx, id, to, missingSince));
      });

  /// Moves the photo [id] to the recycle bin.
  Future<void> delete(int id, {required String root, required String path, required String uri}) async {
    // If the app is killed here, the next update finds the photo in the bin by its id in the media index or by its origin.
    final target = await _bin.put(uri: uri, root: root, path: path);
    final file = binnedFileOf(target);
    if (file == null) throw const FileSystemException('The recycle bin uses an unknown name');
    await _db.execute(
      'UPDATE OR REPLACE photo SET path = ?, folder = ?, origin = ?, expires = ?, '
      'media_id = CASE WHEN ? THEN media_id ELSE 0 END WHERE id = ?',
      // The path as the library knows it: the system shortens long names.
      [target, p.posix.dirname(target), path, file.expires, _bin.cleansItself ? 1 : 0, id],
    );
  }

  /// Removes the photo [id] from the library.
  Future<void> forget(int id) => _db.writeTransaction((tx) async {
    await tx.execute('DELETE FROM photo_tag WHERE photo_id = ?', [id]);
    await tx.execute('DELETE FROM photo WHERE id = ?', [id]);
    await deleteLostFaces(tx);
  });

  Future<void> _noted(
    int id,
    Place from,
    Place to,
    Future<void> Function() work, {
    required bool isCopy,
    required int? missingSince,
  }) async {
    final note = [id, isCopy, from.volume, from.path, to.volume, to.path, missingSince];
    await _db.execute('INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)', [_noteKey, jsonEncode(note)]);
    try {
      await work();
    } finally {
      await _forgetNote();
    }
  }

  Future<void> _forgetNote() => _db.execute('DELETE FROM setting WHERE key = ?', [_noteKey]);

  static Future<void> _follow(SqliteWriteContext tx, int id, Place to, int? missingSince) => tx.execute(
    // A row at the new place is only a memory of a missing photo, as nothing was there.
    'UPDATE OR REPLACE photo SET volume = ?, path = ?, folder = ?, media_id = 0, origin = NULL, expires = NULL, '
    'missing_since = ? WHERE id = ?',
    [to.volume, to.path, to.folder, missingSince, id],
  );

  static Future<void> _insertCopy(SqliteWriteContext tx, int id, Place to, int? missingSince) async {
    final added = await tx.execute(
      'INSERT OR REPLACE INTO photo (volume, path, folder, media_id, missing_since, $_copied) '
      'SELECT ?, ?, ?, 0, ?, $_copied FROM photo WHERE id = ? RETURNING id',
      [to.volume, to.path, to.folder, missingSince, id],
    );
    if (added.firstOrNull case final copy?) await copyFaces(tx, from: id, to: copy['id'] as int);
    await tx.execute(
      'INSERT OR IGNORE INTO photo_tag (photo_id, tag) '
      'SELECT copy.id, tag FROM photo_tag, photo AS copy WHERE photo_id = ? AND copy.volume = ? AND copy.path = ?',
      [id, to.volume, to.path],
    );
  }

  /// Completes or undoes the transfer during which the app was killed. [roots] are the storage volumes.
  Future<void> finishInterrupted(Map<String, String> roots) async {
    final row = await _db.getOptional('SELECT value FROM setting WHERE key = ?', [_noteKey]);
    if (row == null) return;
    if (jsonDecode(row['value'] as String) case [
      final int id,
      final bool isCopy,
      final String fromVolume,
      final String fromPath,
      final String toVolume,
      final String toPath,
      final int? missingSince,
    ]) {
      final (fromRoot, toRoot) = (roots[fromVolume], roots[toVolume]);
      // The storage may come back.
      if (fromRoot == null || toRoot == null) return;
      final (from, to) = (Place(fromVolume, fromRoot, fromPath), Place(toVolume, toRoot, toPath));
      try {
        final (isAtOld, isAtNew) = await (isTaken(from.file), isTaken(to.file)).wait;
        // Without permission nothing is seen, and nothing can be concluded.
        if (!isAtOld && !isAtNew) return;
        await deleteFile(unfinishedCopyOf(to.file));
        final isSame = from.file.toLowerCase() == to.file.toLowerCase();
        if (isAtNew && !isSame) {
          if (isCopy) {
            await _db.writeTransaction((tx) => _insertCopy(tx, id, to, missingSince));
          } else {
            // Compared again before the original goes, as this decision is taken much later.
            if (isAtOld && await isSameFile(from.file, to.file)) await deleteFile(from.file);
            if (!await isTaken(from.file)) {
              await _db.writeTransaction((tx) => _follow(tx, id, to, missingSince));
              await _bin.tidy(from.root, from.path);
            }
          }
        }
      } on FileSystemException catch (e, s) {
        _log.severe('An interrupted copy could not be finished: ${e.osError?.message ?? e.message}', null, s);
        return;
      }
    } else {
      _log.severe('The note of an interrupted copy is damaged and is not used');
    }
    await _forgetNote();
  }
}
