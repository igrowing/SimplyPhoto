import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';

/// Metadata of one file, or why there is none.
sealed class MetadataResult {
  const MetadataResult({this.hasClip = false});

  /// Whether the file is a motion photo (VIE-35).
  final bool hasClip;
}

/// The file was read.
final class MetadataFound extends MetadataResult {
  /// Creates the result.
  const MetadataFound(this.metadata, {super.hasClip});

  /// `null` if the app cannot read metadata of this format.
  final PhotoMetadata? metadata;
}

/// The content of the file is damaged.
final class MetadataDamaged extends MetadataResult {
  /// Creates the result.
  const MetadataDamaged(this.reason, {super.hasClip});

  /// Technical reason. Holds no path.
  final String reason;
}

/// The file could not be opened now. It may work later.
final class MetadataUnreadable extends MetadataResult {
  /// Creates the result.
  const MetadataUnreadable(this.reason);

  /// Technical reason. Holds no path.
  final String reason;
}

/// Reads the metadata of the files [paths], in the same order, away from the UI isolate.
Future<List<MetadataResult>> readMetadataFiles(List<String> paths) =>
    Isolate.run(() => [for (final path in paths) _read(path)]);

/// Reads how the photo [path] was taken, away from the UI isolate.
///
/// Throws a [FormatException] if it is damaged and a [FileSystemException] if it cannot be read.
Future<CameraData> readCameraDataFile(String path) => Isolate.run(() {
  final file = File(path).openSync();
  try {
    return readCameraData(_FileByteSource(file));
  } finally {
    file.closeSync();
  }
});

/// Finds the clip in the motion photo [path], away from the UI isolate.
///
/// Throws a [FormatException] if the file is damaged and a [FileSystemException] if it cannot be read.
Future<MotionClip?> findMotionClipFile(String path) => Isolate.run(() {
  final file = File(path).openSync();
  try {
    return findMotionClip(_FileByteSource(file));
  } finally {
    file.closeSync();
  }
});

/// The outcome of writing metadata into one file.
sealed class WriteResult {
  const WriteResult();
}

/// The file holds the metadata now.
final class MetadataWritten extends WriteResult {
  /// Creates the result.
  const MetadataWritten(this.metadata, {required this.size, required this.isRewritten});

  /// What the app knows about the photo now.
  final PhotoMetadata metadata;

  /// Bytes of the file.
  final int size;

  /// Whether the file had to be changed.
  final bool isRewritten;
}

/// The format of the file cannot hold metadata, or the app cannot write it (EDT-14).
final class MetadataUnsupported extends WriteResult {
  /// Creates the result.
  const MetadataUnsupported();
}

/// The file is as it was (EDT-16).
final class MetadataNotWritten extends WriteResult {
  /// Creates the result.
  const MetadataNotWritten(this.reason, this.details);

  /// Why, for the user.
  final FailureReason reason;

  /// Technical reason. Holds no path.
  final String details;
}

/// Applies [change] to the file [path], away from the UI isolate. [known] is what the library knows.
Future<WriteResult> writeMetadataFile(String path, MetadataChange change, PhotoMetadata known) =>
    Isolate.run(() => _write(path, change, known));

/// Which of the files [paths] cannot be replaced by a changed copy, by their number. Changes nothing.
Future<Map<int, FailureReason>> checkWritableFiles(List<String> paths) => Isolate.run(() {
  final folders = <String, FailureReason?>{};
  return {
    for (final (i, path) in paths.indexed)
      i:
          // Opening a missing file for writing would create it.
          ?(File(path).existsSync()
              ? _check(() => File(path).openSync(mode: FileMode.append).closeSync())
              : FailureReason.missing) ??
          folders.putIfAbsent(p.dirname(path), () => _checkFolder(p.dirname(path))),
  };
});

/// Why nothing can be written into [folder], `null` if it can. Changes nothing.
Future<FailureReason?> checkWritableFolder(String folder) => Isolate.run(() => _checkFolder(folder));

FailureReason? _check(void Function() access) {
  try {
    access();
    return null;
  } on FileSystemException catch (e) {
    return failureReasonOf(e);
  }
}

FailureReason? _checkFolder(String folder) {
  final trial = File(p.join(folder, '.simplyphoto.tmp'));
  return _check(() => trial.createSync(exclusive: true)) ?? _check(trial.deleteSync);
}

/// Why the system refused to change a file, for the user.
FailureReason failureReasonOf(FileSystemException e) => switch (e.osError?.errorCode) {
  2 => FailureReason.missing,
  1 || 13 || 30 => FailureReason.protected,
  28 || 122 => FailureReason.full,
  _ => FailureReason.other,
};

WriteResult _write(String path, MetadataChange change, PhotoMetadata known) {
  final file = File(path);
  // The dot keeps the system and other galleries from listing the copy.
  final copy = File(p.join(p.dirname(path), '.${p.basename(path)}.tmp'));
  try {
    final before = file.statSync();
    if (before.type == FileSystemEntityType.notFound) {
      return const MetadataNotWritten(FailureReason.missing, 'The file is gone');
    }
    final opened = file.openSync();
    final RewrittenPhoto? rewritten;
    try {
      rewritten = rewriteMetadata(_FileByteSource(opened), change, known: known);
      if (rewritten == null) return const MetadataUnsupported();
      final parts = rewritten.parts;
      if (parts == null) return MetadataWritten(rewritten.metadata, size: before.size, isRewritten: false);
      _writeParts(copy, opened, parts);
    } finally {
      opened.closeSync();
    }
    final size = copy.lengthSync();
    final written = _read(copy.path);
    if (size != rewritten.parts?.fold<int>(0, (sum, part) => sum + part.length) ||
        written is! MetadataFound ||
        !isWritten(written.metadata ?? const PhotoMetadata(), rewritten.metadata, change)) {
      return const MetadataNotWritten(FailureReason.damaged, 'The written copy could not be read back');
    }
    try {
      copy.setLastModifiedSync(before.modified);
    } on FileSystemException catch (e) {
      // Some memory cards refuse that. It does not make the photo worse.
      Logger('MetadataFiles').warning('The date of a file could not be kept: ${e.osError?.message ?? e.message}');
    }
    final now = file.statSync();
    if (now.size != before.size || now.modified != before.modified) {
      return const MetadataNotWritten(FailureReason.changed, 'The file changed while it was edited');
    }
    copy.renameSync(path);
    return MetadataWritten(rewritten.metadata, size: size, isRewritten: true);
  } on FileSystemException catch (e) {
    return MetadataNotWritten(failureReasonOf(e), e.osError?.message ?? e.message);
  } on FormatException catch (e) {
    return MetadataNotWritten(FailureReason.damaged, e.message);
  } on MetadataNotWritable catch (e) {
    return MetadataNotWritten(FailureReason.damaged, e.reason);
  } finally {
    // It is there only if something went wrong.
    if (copy.existsSync()) copy.deleteSync();
  }
}

void _writeParts(File copy, RandomAccessFile old, List<FilePart> parts) {
  const blockSize = 1024 * 1024;
  final target = copy.openSync(mode: FileMode.write);
  try {
    for (final part in parts) {
      switch (part) {
        case NewPart(:final bytes):
          target.writeFromSync(bytes);
        case OldPart(:final offset, :final length):
          old.setPositionSync(offset);
          for (var left = length; left > 0;) {
            final block = old.readSync(left < blockSize ? left : blockSize);
            if (block.isEmpty) throw const FormatException('Unexpected end of file');
            target.writeFromSync(block);
            left -= block.length;
          }
      }
    }
    target.flushSync();
  } finally {
    target.closeSync();
  }
}

MetadataResult _read(String path) {
  final RandomAccessFile file;
  try {
    file = File(path).openSync();
  } on FileSystemException catch (e) {
    return MetadataUnreadable(e.osError?.message ?? e.message);
  }
  final source = _FileByteSource(file);
  bool hasClip() {
    try {
      return findMotionClip(source) != null;
    } on FormatException {
      // The metadata is damaged too, which is told there, or the photo names a clip that is cut off.
      return false;
    }
  }

  try {
    try {
      return MetadataFound(readMetadata(source), hasClip: hasClip());
    } on FormatException catch (e) {
      return MetadataDamaged(e.message, hasClip: hasClip());
    }
  } on FileSystemException catch (e) {
    return MetadataUnreadable(e.osError?.message ?? e.message);
  } finally {
    file.closeSync();
  }
}

/// Reads a file in blocks, as metadata readers ask for many small pieces.
class _FileByteSource implements ByteSource {
  _FileByteSource(this._file) : length = _file.lengthSync();

  static const _blockSize = 64 * 1024;

  final RandomAccessFile _file;
  Uint8List _block = Uint8List(0);
  int _blockStart = 0;

  @override
  final int length;

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0 || count < 0 || offset + count > length) throw const FormatException('Unexpected end of file');
    if (offset < _blockStart || offset + count > _blockStart + _block.length) {
      _file.setPositionSync(offset);
      _block = _file.readSync(count > _blockSize ? count : _blockSize);
      _blockStart = offset;
      if (_block.length < count) throw const FormatException('Unexpected end of file');
    }
    return Uint8List.sublistView(_block, offset - _blockStart, offset - _blockStart + count);
  }
}
