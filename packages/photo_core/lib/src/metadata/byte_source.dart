import 'dart:typed_data';

/// Random access to the bytes of a file, so that only the needed parts are read.
abstract interface class ByteSource {
  /// Number of bytes.
  int get length;

  /// Reads [count] bytes from [offset]. Throws a [FormatException] if the file ends before.
  Uint8List read(int offset, int count);
}

/// Bytes in memory.
class MemoryByteSource implements ByteSource {
  /// Creates a source that reads [bytes].
  const MemoryByteSource(this.bytes);

  /// The content.
  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0 || count < 0 || offset + count > bytes.length) throw const FormatException('Unexpected end of file');
    return Uint8List.sublistView(bytes, offset, offset + count);
  }
}
