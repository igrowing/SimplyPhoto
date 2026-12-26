import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';

/// Metadata of one file, or why there is none.
sealed class MetadataResult {
  const MetadataResult();
}

/// The file was read.
final class MetadataFound extends MetadataResult {
  /// Creates the result.
  const MetadataFound(this.metadata);

  /// `null` if the app cannot read metadata of this format.
  final PhotoMetadata? metadata;
}

/// The content of the file is damaged.
final class MetadataDamaged extends MetadataResult {
  /// Creates the result.
  const MetadataDamaged(this.reason);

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

MetadataResult _read(String path) {
  final RandomAccessFile file;
  try {
    file = File(path).openSync();
  } on FileSystemException catch (e) {
    return MetadataUnreadable(e.osError?.message ?? e.message);
  }
  try {
    return MetadataFound(readMetadata(_FileByteSource(file)));
  } on FormatException catch (e) {
    return MetadataDamaged(e.message);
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
