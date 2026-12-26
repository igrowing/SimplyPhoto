import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/src/metadata/byte_source.dart';
import 'package:photo_core/src/metadata/camera_data.dart';
import 'package:photo_core/src/metadata/exif.dart';
import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:photo_core/src/metadata/xmp.dart';

const _maxBlock = 16 * 1024 * 1024;
final Uint8List _exifHeader = latin1.encode('Exif\u0000\u0000');
final Uint8List _xmpHeader = latin1.encode('http://ns.adobe.com/xap/1.0/\u0000');
final Uint8List _pngXmpHeader = latin1.encode('XML:com.adobe.xmp\u0000\u0000\u0000');

/// Reads EXIF and XMP of a JPEG, PNG or WebP. EXIF comes first, XMP fills what is missing.
///
/// Returns `null` for other formats. Throws a [FormatException] if the file is damaged so that nothing can be
/// read. If only one of the two blocks is damaged, the other is used.
PhotoMetadata? readMetadata(ByteSource source) => _readBlocks(source)?.parse();

/// Reads how a photo was taken from the EXIF of a JPEG, PNG or WebP. Empty if there is none.
///
/// Throws a [FormatException] if the file is damaged.
CameraData readCameraData(ByteSource source) => switch (_readBlocks(source)?.exif) {
  final block? => readExifCameraData(block),
  null => const CameraData(),
};

_Blocks? _readBlocks(ByteSource source) {
  if (source.length < 12) throw const FormatException('File is too short');
  final head = source.read(0, 12);
  final blocks = _Blocks();
  if (head[0] == 0xFF && head[1] == 0xD8) {
    _readJpeg(source, blocks);
  } else if (_startsWith(head, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    _readPng(source, blocks);
  } else if (_startsWith(head, latin1.encode('RIFF')) && latin1.decode(head.sublist(8)) == 'WEBP') {
    _readWebP(source, blocks);
  } else {
    return null;
  }
  return blocks;
}

class _Blocks {
  Uint8List? exif;
  Uint8List? xmp;

  PhotoMetadata parse() {
    final found = <PhotoMetadata>[];
    FormatException? problem;
    for (final read in [
      if (exif case final block?) () => readExif(block),
      if (xmp case final block?) () => readXmp(utf8.decode(block, allowMalformed: true)),
    ]) {
      try {
        found.add(read());
      } on FormatException catch (e) {
        problem = e;
      }
    }
    if (found.isEmpty && problem != null) throw problem;
    return found.fold(const PhotoMetadata(), (all, next) => all.orElse(next));
  }
}

void _readJpeg(ByteSource source, _Blocks blocks) {
  var at = 2;
  while (at + 4 <= source.length) {
    final head = source.read(at, 4);
    if (head[0] != 0xFF) return;
    final marker = head[1];
    if (marker == 0xFF) {
      at++;
      continue;
    }
    // The picture itself begins. Metadata comes before it.
    if (marker == 0xDA || marker == 0xD9) return;
    final length = head[2] << 8 | head[3];
    if (length < 2) throw const FormatException('JPEG segment is damaged');
    if (marker == 0xE1 && at + 2 + length <= source.length) {
      final data = source.read(at + 4, length - 2);
      if (_startsWith(data, _exifHeader)) blocks.exif ??= Uint8List.sublistView(data, _exifHeader.length);
      if (_startsWith(data, _xmpHeader)) blocks.xmp ??= Uint8List.sublistView(data, _xmpHeader.length);
    }
    at += 2 + length;
  }
}

void _readPng(ByteSource source, _Blocks blocks) {
  var at = 8;
  while (at + 12 <= source.length) {
    final head = source.read(at, 8);
    final length = ByteData.sublistView(head).getUint32(0);
    final type = latin1.decode(head.sublist(4));
    if (type == 'IEND') return;
    if (type == 'eXIf' && length <= _maxBlock) blocks.exif ??= source.read(at + 8, length);
    if (type == 'iTXt' && length <= _maxBlock) {
      final data = source.read(at + 8, length);
      // Keyword, "not compressed", method, then empty language and keyword, each ended by 0.
      if (_startsWith(data, _pngXmpHeader)) {
        final language = data.indexOf(0, _pngXmpHeader.length);
        final keyword = language < 0 ? -1 : data.indexOf(0, language + 1);
        if (keyword >= 0) blocks.xmp ??= Uint8List.sublistView(data, keyword + 1);
      }
    }
    at += 12 + length;
  }
}

void _readWebP(ByteSource source, _Blocks blocks) {
  var at = 12;
  while (at + 8 <= source.length) {
    final head = source.read(at, 8);
    final length = ByteData.sublistView(head).getUint32(4, Endian.little);
    final type = latin1.decode(head.sublist(0, 4));
    if ((type == 'EXIF' || type == 'XMP ') && length <= _maxBlock) {
      final data = source.read(at + 8, length);
      if (type == 'XMP ') {
        blocks.xmp ??= data;
      } else {
        blocks.exif ??= _startsWith(data, _exifHeader) ? Uint8List.sublistView(data, _exifHeader.length) : data;
      }
    }
    at += 8 + length + length % 2;
  }
}

bool _startsWith(Uint8List data, List<int> start) {
  if (data.length < start.length) return false;
  for (var i = 0; i < start.length; i++) {
    if (data[i] != start[i]) return false;
  }
  return true;
}
