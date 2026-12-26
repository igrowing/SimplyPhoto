import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/src/metadata/byte_source.dart';
import 'package:photo_core/src/metadata/exif.dart';
import 'package:photo_core/src/metadata/exif_editor.dart';
import 'package:photo_core/src/metadata/metadata_change.dart';
import 'package:photo_core/src/metadata/metadata_reader.dart';
import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:photo_core/src/metadata/xmp.dart';

/// The metadata cannot be written into the file without losing something. The file stays as it is (`EDT-16`).
class MetadataNotWritable implements Exception {
  /// Creates the exception.
  const MetadataNotWritable(this.reason);

  /// Technical reason for the log. Holds no path.
  final String reason;

  @override
  String toString() => 'MetadataNotWritable: $reason';
}

/// A part of a file to write.
sealed class FilePart {
  const FilePart();

  /// Number of bytes.
  int get length;
}

/// Bytes [offset] to [offset] + [length] of the old file.
final class OldPart extends FilePart {
  /// Creates the part.
  const OldPart(this.offset, this.length);

  /// Where it begins.
  final int offset;

  @override
  final int length;
}

/// New bytes.
final class NewPart extends FilePart {
  /// Creates the part.
  const NewPart(this.bytes);

  /// The content.
  final Uint8List bytes;

  @override
  int get length => bytes.length;
}

/// A file with changed metadata.
class RewrittenPhoto {
  /// Creates it.
  const RewrittenPhoto({required this.parts, required this.metadata});

  /// The new content, `null` if the file says all that already.
  final List<FilePart>? parts;

  /// What the app knows about the photo after the change.
  final PhotoMetadata metadata;
}

/// Applies [change] to a JPEG, PNG or WebP. [known] is what the library knows about the photo.
///
/// Only fields that [change] names are written (`EDT-2`, `EDT-19`). The picture is copied byte by byte (`EDT-15`).
/// Returns `null` for other formats. Throws a [MetadataNotWritable] or a [FormatException] if it is not possible.
RewrittenPhoto? rewriteMetadata(ByteSource source, MetadataChange change, {required PhotoMetadata known}) {
  final format = photoFormatOf(source);
  final blocks = readMetadataBlocks(source);
  if (format == null || blocks == null) return null;
  var isExifDamaged = false;
  try {
    if (blocks.exif case final block?) readExif(block);
  } on FormatException {
    isExifDamaged = true;
  }
  final file = isExifDamaged && blocks.xmp == null ? const PhotoMetadata() : blocks.parse();
  final before = mergeMetadata(file, known);
  final after = change.applyTo(before);

  final hasTitle = change.title != null && after.title != file.title;
  final hasDescription = change.description != null && after.description != file.description;
  final hasDate = change.date != null && after.taken != file.taken;
  final hasPosition = change.position != null && (after.latitude != file.latitude || after.longitude != file.longitude);
  final hasRating = change.rating != null && after.rating != file.rating;
  final changesTags = change.addedTags.isNotEmpty || change.removedTags.isNotEmpty;
  final tags = after.tags ?? const <String>[];
  final hasTags = changesTags && !_isSame(tags, file.tags ?? const []);
  if (!hasTitle && !hasDescription && !hasDate && !hasPosition && !hasRating && !hasTags) {
    return RewrittenPhoto(parts: null, metadata: after);
  }
  final place = switch ((after.latitude, after.longitude)) {
    (final latitude?, final longitude?) => (latitude, longitude),
    _ => null,
  };

  Uint8List? xmp;
  if (blocks.hasPackedXmp && blocks.xmp == null) throw const MetadataNotWritable('Packed XMP');
  if (blocks.xmp != null || hasTitle || hasDescription || hasRating || hasTags) {
    final packet = switch (blocks.xmp) {
      final block? => XmpPacket.parse(utf8.decode(block)),
      null => XmpPacket.empty(),
    };
    if (hasTitle) packet.title = after.title;
    if (hasDescription) packet.description = after.description;
    if (hasDate) packet.taken = after.taken;
    if (hasPosition) packet.position = place;
    if (hasRating) packet.rating = after.rating;
    if (hasTags) packet.tags = tags;
    xmp = utf8.encode(packet.finish());
  }

  Uint8List? exif;
  // Damaged EXIF stays as it is, if the change does not need it.
  if (isExifDamaged ? hasDate || hasPosition : blocks.exif != null || hasDate || hasPosition) {
    final editor = ExifEditor(blocks.exif);
    if (hasTitle) editor.title = after.title;
    if (hasDescription) editor.setDescription(after.description, old: before.description);
    if (hasDate) editor.taken = after.taken;
    if (hasPosition) editor.position = place;
    if (hasRating) editor.rating = after.rating;
    if (hasTags) editor.tags = tags;
    exif = editor.finish();
  }
  final parts = switch (format) {
    PhotoFormat.jpeg => _writeJpeg(source, exif: exif, xmp: xmp),
    PhotoFormat.png => _writePng(source, exif: exif, xmp: xmp),
    PhotoFormat.webp => _writeWebP(source, exif: exif, xmp: xmp),
  };
  return RewrittenPhoto(parts: parts, metadata: after);
}

/// Whether [found], read from a written file, says what was [wanted] after [change].
bool isWritten(PhotoMetadata found, PhotoMetadata wanted, MetadataChange change) {
  bool isNear(double? a, double? b) => a == null || b == null ? a == b : (a - b).abs() < 1e-6;
  return (change.title == null || found.title == wanted.title) &&
      (change.description == null || found.description == wanted.description) &&
      (change.date == null || found.taken == wanted.taken) &&
      (change.position == null ||
          isNear(found.latitude, wanted.latitude) && isNear(found.longitude, wanted.longitude)) &&
      (change.rating == null || found.rating == wanted.rating) &&
      (change.addedTags.isEmpty && change.removedTags.isEmpty ||
          _isSame(found.tags ?? const [], wanted.tags ?? const []));
}

bool _isSame(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  final others = b.toSet();
  return a.every(others.contains);
}

const _maxSegment = 0xFFFF - 2;
final Uint8List _mpfHeader = latin1.encode('MPF\u0000');

List<FilePart> _writeJpeg(ByteSource source, {required Uint8List? exif, required Uint8List? xmp}) {
  Uint8List segment(Uint8List header, Uint8List data) {
    final length = header.length + data.length;
    if (length > _maxSegment) throw const MetadataNotWritable('Too much metadata for a JPEG');
    return Uint8List.fromList([0xFF, 0xE1, length + 2 >> 8, length + 2 & 0xFF, ...header, ...data]);
  }

  final segments = <({int start, int end, int marker, Uint8List head})>[];
  var at = 2;
  while (at + 4 <= source.length) {
    final head = source.read(at, 4);
    if (head[0] != 0xFF) throw const FormatException('JPEG segment is damaged');
    if (head[1] == 0xFF) {
      at++;
      continue;
    }
    if (head[1] == 0xDA || head[1] == 0xD9) break;
    final length = head[2] << 8 | head[3];
    final end = at + 2 + length;
    if (length < 2 || end > source.length) throw const FormatException('JPEG segment is damaged');
    final shown = length - 2 < xmpHeader.length ? length - 2 : xmpHeader.length;
    segments.add((start: at, end: end, marker: head[1], head: source.read(at + 4, shown)));
    at = end;
  }

  final oldExif = segments.where((s) => s.marker == 0xE1 && startsWith(s.head, exifHeader)).firstOrNull;
  final oldXmp = segments.where((s) => s.marker == 0xE1 && startsWith(s.head, xmpHeader)).firstOrNull;
  // JFIF wants to be first, EXIF comes next, then XMP.
  final first = segments.isNotEmpty && segments.first.marker == 0xE0 ? segments.first.end : 2;
  final exifSegment = exif == null ? null : segment(exifHeader, exif);
  final xmpSegment = xmp == null ? null : segment(xmpHeader, xmp);
  final edits = [
    if (exifSegment != null) (start: oldExif?.start ?? first, end: oldExif?.end ?? first, bytes: exifSegment),
    if (xmpSegment != null)
      if (oldXmp != null)
        (start: oldXmp.start, end: oldXmp.end, bytes: xmpSegment)
      else
        (start: oldExif?.end ?? first, end: oldExif?.end ?? first, bytes: xmpSegment),
  ];
  int grownBefore(int place) =>
      edits.where((e) => e.end <= place).fold(0, (sum, e) => sum + e.bytes.length - (e.end - e.start));
  final grown = grownBefore(source.length);
  if (grown != 0) {
    for (final index in segments.where((s) => s.marker == 0xE2 && startsWith(s.head, _mpfHeader))) {
      final bytes = Uint8List.fromList(source.read(index.start, index.end - index.start));
      final after = grown - grownBefore(index.start);
      if (_moveFurtherImages(bytes, 4 + _mpfHeader.length, primary: grown, offsets: after)) {
        edits.add((start: index.start, end: index.end, bytes: bytes));
      }
    }
  }
  return _assemble(source, edits);
}

/// A JPEG may hold further images after the first one, such as the brightness map of an Ultra HDR photo. Their list
/// names the length of the first image, and places relative to the list itself. Returns whether [segment] was changed.
bool _moveFurtherImages(Uint8List segment, int start, {required int primary, required int offsets}) {
  final data = ByteData.sublistView(segment, start);
  final Endian endian;
  if (data.lengthInBytes < 10) return false;
  if (data.getUint16(0) == 0x4949) {
    endian = Endian.little;
  } else if (data.getUint16(0) == 0x4D4D) {
    endian = Endian.big;
  } else {
    return false;
  }
  final directory = data.getUint32(4, endian);
  if (directory + 2 > data.lengthInBytes) return false;
  final count = data.getUint16(directory, endian);
  for (var i = 0, at = directory + 2; i < count && at + 12 <= data.lengthInBytes; i++, at += 12) {
    if (data.getUint16(at, endian) != 0xB002) continue;
    final size = data.getUint32(at + 4, endian);
    final list = data.getUint32(at + 8, endian);
    if (size < 32 || list + size > data.lengthInBytes) return false;
    for (var entry = list; entry + 16 <= list + size; entry += 16) {
      final place = data.getUint32(entry + 8, endian);
      if (place == 0) {
        data.setUint32(entry + 4, data.getUint32(entry + 4, endian) + primary, endian);
      } else {
        data.setUint32(entry + 8, place + offsets, endian);
      }
    }
    return true;
  }
  return false;
}

List<FilePart> _writePng(ByteSource source, {required Uint8List? exif, required Uint8List? xmp}) {
  final chunks = <({int start, int end, String type, bool isXmp})>[];
  var at = 8;
  while (at + 12 <= source.length) {
    final head = source.read(at, 8);
    final length = ByteData.sublistView(head).getUint32(0);
    final type = latin1.decode(Uint8List.sublistView(head, 4));
    final end = at + 12 + length;
    if (end > source.length) throw const FormatException('PNG chunk is damaged');
    final isXmp =
        type == 'iTXt' &&
        length >= pngXmpKeyword.length &&
        startsWith(source.read(at + 8, pngXmpKeyword.length), pngXmpKeyword);
    chunks.add((start: at, end: end, type: type, isXmp: isXmp));
    at = end;
    if (type == 'IEND') break;
  }
  if (chunks.isEmpty || chunks.first.type != 'IHDR') throw const FormatException('PNG has no header');
  final first = chunks.first.end;
  final oldExif = chunks.where((c) => c.type == 'eXIf').firstOrNull;
  final oldXmp = chunks.where((c) => c.isXmp).firstOrNull;
  Uint8List chunk(String type, List<int> data) {
    final body = Uint8List.fromList([...latin1.encode(type), ...data]);
    final bytes = Uint8List(body.length + 8)..setAll(4, body);
    ByteData.sublistView(bytes)
      ..setUint32(0, data.length)
      ..setUint32(body.length + 4, _crc(body));
    return bytes;
  }

  return _assemble(source, [
    if (exif != null) (start: oldExif?.start ?? first, end: oldExif?.end ?? first, bytes: chunk('eXIf', exif)),
    if (xmp != null)
      // Not packed, and no language and no translated keyword.
      (
        start: oldXmp?.start ?? first,
        end: oldXmp?.end ?? first,
        bytes: chunk('iTXt', [...pngXmpKeyword, 0, 0, 0, 0, ...xmp]),
      ),
  ]);
}

final Uint32List _crcTable = Uint32List.fromList([
  for (var i = 0; i < 256; i++) Iterable<int>.generate(8).fold(i, (c, _) => c.isOdd ? 0xEDB88320 ^ c >> 1 : c >> 1),
]);

int _crc(Uint8List bytes) =>
    bytes.fold(0xFFFFFFFF, (crc, byte) => _crcTable[(crc ^ byte) & 0xFF] ^ crc >> 8) ^ 0xFFFFFFFF;

List<FilePart> _writeWebP(ByteSource source, {required Uint8List? exif, required Uint8List? xmp}) {
  final end = ByteData.sublistView(source.read(4, 4)).getUint32(0, Endian.little) + 8;
  if (end > source.length) throw const FormatException('WebP is cut');
  final chunks = <({int start, int end, String type, int length})>[];
  var at = 12;
  while (at + 8 <= end) {
    final head = source.read(at, 8);
    final length = ByteData.sublistView(head).getUint32(4, Endian.little);
    final next = at + 8 + length + length % 2;
    // A last chunk without its filling byte is common.
    if (next > end + 1 || at + 8 + length > end) throw const FormatException('WebP chunk is damaged');
    chunks.add((start: at, end: next > end ? end : next, type: latin1.decode(head.sublist(0, 4)), length: length));
    at = next;
  }
  if (chunks.isEmpty) throw const FormatException('WebP is empty');
  Uint8List chunk(String type, Uint8List data) {
    final bytes = Uint8List(8 + data.length + data.length % 2)
      ..setAll(0, latin1.encode(type))
      ..setAll(8, data);
    ByteData.sublistView(bytes).setUint32(4, data.length, Endian.little);
    return bytes;
  }

  const exifFlag = 0x08, xmpFlag = 0x04;
  final first = chunks.first;
  final header = first.type == 'VP8X'
      ? Uint8List.fromList(source.read(first.start + 8, first.length))
      : _webPHeader(source, first.type, first.start + 8);
  if (header.length < 10) throw const FormatException('WebP header is damaged');
  if (exif != null) header[0] |= exifFlag;
  if (xmp != null) header[0] |= xmpFlag;
  final body = <FilePart>[NewPart(chunk('VP8X', header))];
  for (final old in chunks) {
    final isReplaced = old.type == 'VP8X' || old.type == 'EXIF' && exif != null || old.type == 'XMP ' && xmp != null;
    if (old.type == 'XMP ' && exif != null) {
      body.add(NewPart(chunk('EXIF', exif)));
      exif = null;
    }
    if (isReplaced) continue;
    body.add(OldPart(old.start, old.end - old.start));
    if ((old.end - old.start).isOdd) body.add(NewPart(Uint8List(1)));
  }
  if (exif != null) body.add(NewPart(chunk('EXIF', exif)));
  if (xmp != null) body.add(NewPart(chunk('XMP ', xmp)));
  final riff = Uint8List(12)
    ..setAll(0, latin1.encode('RIFF'))
    ..setAll(8, latin1.encode('WEBP'));
  ByteData.sublistView(riff).setUint32(4, body.fold(4, (sum, part) => sum + part.length), Endian.little);
  return [NewPart(riff), ...body, if (end < source.length) OldPart(end, source.length - end)];
}

/// The header that a WebP needs as soon as it has metadata, made from the picture at [at].
Uint8List _webPHeader(ByteSource source, String type, int at) {
  final data = ByteData.sublistView(source.read(at, 10));
  final int width;
  final int height;
  var hasAlpha = false;
  if (type == 'VP8 ') {
    width = data.getUint16(6, Endian.little) & 0x3FFF;
    height = data.getUint16(8, Endian.little) & 0x3FFF;
  } else if (type == 'VP8L' && data.getUint8(0) == 0x2F) {
    final bits = data.getUint32(1, Endian.little);
    width = (bits & 0x3FFF) + 1;
    height = (bits >> 14 & 0x3FFF) + 1;
    hasAlpha = bits >> 28 & 1 == 1;
  } else {
    throw const FormatException('WebP has no picture');
  }
  final header = ByteData(10)
    ..setUint8(0, hasAlpha ? 0x10 : 0)
    ..setUint16(4, width - 1 & 0xFFFF, Endian.little)
    ..setUint8(6, width - 1 >> 16)
    ..setUint16(7, height - 1 & 0xFFFF, Endian.little)
    ..setUint8(9, height - 1 >> 16);
  return header.buffer.asUint8List();
}

/// The old file with [edits] in place of what they cover. Edits at the same place keep their order.
List<FilePart> _assemble(ByteSource source, List<({int start, int end, Uint8List bytes})> edits) {
  final ordered = [...edits.indexed]
    ..sort((a, b) => a.$2.start != b.$2.start ? a.$2.start.compareTo(b.$2.start) : a.$1.compareTo(b.$1));
  final parts = <FilePart>[];
  var at = 0;
  for (final (_, edit) in ordered) {
    if (edit.start > at) parts.add(OldPart(at, edit.start - at));
    parts.add(NewPart(edit.bytes));
    at = edit.end;
  }
  if (at < source.length) parts.add(OldPart(at, source.length - at));
  return parts;
}
