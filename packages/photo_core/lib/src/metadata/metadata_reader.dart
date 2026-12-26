import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/src/metadata/byte_source.dart';
import 'package:photo_core/src/metadata/camera_data.dart';
import 'package:photo_core/src/metadata/exif.dart';
import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:photo_core/src/metadata/xmp.dart';

const _maxBlock = 16 * 1024 * 1024;

/// Begins an EXIF segment of a JPEG.
final Uint8List exifHeader = latin1.encode('Exif\u0000\u0000');

/// Begins an XMP segment of a JPEG.
final Uint8List xmpHeader = latin1.encode('http://ns.adobe.com/xap/1.0/\u0000');

/// Keyword of the text chunk of a PNG that holds XMP.
final Uint8List pngXmpKeyword = latin1.encode('XML:com.adobe.xmp\u0000');

/// Begins every PNG.
const pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// Formats whose metadata the app reads and writes (`EDT-12`).
enum PhotoFormat {
  /// JPEG.
  jpeg,

  /// PNG.
  png,

  /// WebP.
  webp,
}

/// The format of the file by its first bytes, `null` for any other.
///
/// Throws a [FormatException] if the file is too short for a photo.
PhotoFormat? photoFormatOf(ByteSource source) {
  if (source.length < 12) throw const FormatException('File is too short');
  final head = source.read(0, 12);
  if (head[0] == 0xFF && head[1] == 0xD8) return PhotoFormat.jpeg;
  if (startsWith(head, pngSignature)) return PhotoFormat.png;
  return latin1.decode(head.sublist(0, 4)) == 'RIFF' && latin1.decode(head.sublist(8)) == 'WEBP'
      ? PhotoFormat.webp
      : null;
}

/// Reads EXIF and XMP of a JPEG, PNG or WebP. Date, position and rating come from EXIF first, texts and tags from XMP
/// first. The other one fills what is missing.
///
/// Returns `null` for other formats. Throws a [FormatException] if the file is damaged so that nothing can be
/// read. If only one of the two blocks is damaged, the other is used.
PhotoMetadata? readMetadata(ByteSource source) => readMetadataBlocks(source)?.parse();

/// Reads how a photo was taken from the EXIF of a JPEG, PNG or WebP. Empty if there is none.
///
/// Throws a [FormatException] if the file is damaged.
CameraData readCameraData(ByteSource source) => switch (readMetadataBlocks(source)?.exif) {
  final block? => readExifCameraData(block),
  null => const CameraData(),
};

/// Finds the metadata of a JPEG, PNG or WebP. `null` for other formats.
///
/// Throws a [FormatException] if the file is damaged.
MetadataBlocks? readMetadataBlocks(ByteSource source) {
  final format = photoFormatOf(source);
  if (format == null) return null;
  final blocks = MetadataBlocks();
  switch (format) {
    case PhotoFormat.jpeg:
      _readJpeg(source, blocks);
    case PhotoFormat.png:
      _readPng(source, blocks);
    case PhotoFormat.webp:
      _readWebP(source, blocks);
  }
  return blocks;
}

/// The metadata of a file as bytes.
class MetadataBlocks {
  /// EXIF, from its byte order mark on.
  Uint8List? exif;

  /// XMP as UTF-8.
  Uint8List? xmp;

  /// Whether there is XMP in a form that the app does not read.
  bool hasPackedXmp = false;

  /// What the blocks say.
  ///
  /// Throws a [FormatException] if they are damaged so that nothing can be read.
  PhotoMetadata parse() {
    FormatException? problem;
    PhotoMetadata? read(PhotoMetadata Function() parse) {
      try {
        return parse();
      } on FormatException catch (e) {
        problem = e;
        return null;
      }
    }

    final fromExif = switch (exif) {
      final block? => read(() => readExif(block)),
      null => null,
    };
    final fromXmp = switch (xmp) {
      final block? => read(() => readXmp(utf8.decode(block, allowMalformed: true))),
      null => null,
    };
    if (problem case final problem? when fromExif == null && fromXmp == null) throw problem;
    final texts = fromXmp ?? const PhotoMetadata();
    final values = fromExif ?? const PhotoMetadata();
    final (byTexts, byValues) = (texts.orElse(values), values.orElse(texts));
    return PhotoMetadata(
      title: byTexts.title,
      description: byTexts.description,
      taken: byValues.taken,
      latitude: byValues.latitude,
      longitude: byValues.longitude,
      rating: byValues.rating,
      tags: byTexts.tags,
    );
  }
}

void _readJpeg(ByteSource source, MetadataBlocks blocks) {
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
      if (startsWith(data, exifHeader)) blocks.exif ??= Uint8List.sublistView(data, exifHeader.length);
      if (startsWith(data, xmpHeader)) blocks.xmp ??= Uint8List.sublistView(data, xmpHeader.length);
    }
    at += 2 + length;
  }
}

void _readPng(ByteSource source, MetadataBlocks blocks) {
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
      final start = pngXmpKeyword.length + 2;
      if (startsWith(data, pngXmpKeyword) && data.length >= start) {
        final language = data.indexOf(0, start);
        final keyword = language < 0 ? -1 : data.indexOf(0, language + 1);
        if (data[pngXmpKeyword.length] != 0) {
          blocks.hasPackedXmp = true;
        } else if (keyword >= 0) {
          blocks.xmp ??= Uint8List.sublistView(data, keyword + 1);
        }
      }
    }
    at += 12 + length;
  }
}

void _readWebP(ByteSource source, MetadataBlocks blocks) {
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
        blocks.exif ??= startsWith(data, exifHeader) ? Uint8List.sublistView(data, exifHeader.length) : data;
      }
    }
    at += 8 + length + length % 2;
  }
}

/// Whether [data] begins with [start].
bool startsWith(Uint8List data, List<int> start) {
  if (data.length < start.length) return false;
  for (var i = 0; i < start.length; i++) {
    if (data[i] != start[i]) return false;
  }
  return true;
}
