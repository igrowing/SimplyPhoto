import 'dart:io';

/// A small text file in the app's own folder (TAG-8).
abstract interface class TextFile {
  /// The content, or `null` if the file was never written. Throws a [FileSystemException] if it cannot be read.
  Future<String?> read();

  /// Replaces the content in one step. Throws a [FileSystemException].
  Future<void> write(String text);
}

/// [TextFile] on the disk.
class DiskTextFile implements TextFile {
  /// Creates the access to the file at [path].
  const DiskTextFile(this.path);

  /// Where it is.
  final String path;

  @override
  Future<String?> read() async {
    final file = File(path);
    return await file.exists() ? await file.readAsString() : null;
  }

  @override
  Future<void> write(String text) async {
    final copy = File('$path.tmp');
    await copy.writeAsString(text, flush: true);
    await copy.rename(path);
  }
}
