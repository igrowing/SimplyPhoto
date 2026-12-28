import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:photo_core/src/folder_rules.dart';
import 'package:photo_core/src/photo.dart';

/// [name] with a number before its extension, such as `a(1).jpg` (`OPS-3`). The number 0 gives [name] itself.
String numberedName(String name, int number) {
  if (number < 0) throw ArgumentError.value(number, 'number', 'must not be negative');
  if (number == 0) return name;
  final extension = p.posix.extension(name);
  return '${name.substring(0, name.length - extension.length)}($number)$extension';
}

/// [name], or the first numbered form of it that is not taken (`OPS-3`).
Future<String> freeName(String name, Future<bool> Function(String name) isTaken) async {
  for (var number = 0; ; number++) {
    final candidate = numberedName(name, number);
    if (!await isTaken(candidate)) return candidate;
  }
}

/// The name of the photo [oldName] after the user entered [text], which has no extension (`VIE-15`).
///
/// The extension stays, as it tells other apps what is in the file. Throws a [FolderException] if the name is not
/// allowed.
String renamedPhoto(String oldName, String text) {
  final name = text.trim() + p.posix.extension(oldName);
  if (text.trim().isEmpty || !isAllowedFolderName(name) || utf8.encode(name).length > longestPhotoName) {
    throw const FolderException(FolderProblem.name);
  }
  return name;
}

const _imageExtensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.heic', '.heif', '.avif', '.dng'};
const _videoExtensions = {'.mp4', '.m4v', '.mov', '.3gp', '.3g2', '.mkv', '.webm', '.avi', '.ts'};

/// The kind of the file at [path] by its extension, where the system does not tell. `null` if it is not a photo.
PhotoKind? kindOfFile(String path) {
  final extension = p.posix.extension(path).toLowerCase();
  if (_imageExtensions.contains(extension)) return PhotoKind.image;
  return _videoExtensions.contains(extension) ? PhotoKind.video : null;
}

/// Whether the file at [path] is a document with pages, which the app does not show although the system calls it an
/// image (`LIB-23`): DjVu.
bool isDocument(String path, String? mimeType) =>
    const {'.djvu', '.djv'}.contains(p.posix.extension(path).toLowerCase()) ||
    (mimeType?.toLowerCase().contains('djvu') ?? false);

/// Whether the file at [path] is an AVI video. Not every phone can play it (`LIB-24`).
bool isAvi(String path, String? mimeType) =>
    p.posix.extension(path).toLowerCase() == '.avi' ||
    const {'video/avi', 'video/x-msvideo', 'video/msvideo'}.contains(mimeType?.toLowerCase());

/// Whether the file at [path] is left out although the system lists it: documents (`LIB-23`), and AVI videos on a phone
/// that does not play them (`LIB-24`).
bool isLeftOut(String path, String? mimeType, {required bool playsAvi}) =>
    isDocument(path, mimeType) || (!playsAvi && isAvi(path, mimeType));

/// Bytes of the longest name. Leaves room for what the recycle bin and unfinished copies add to it.
const longestPhotoName = 225;
