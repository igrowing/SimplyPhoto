import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/src/metadata/camera_data.dart';
import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:photo_core/src/tags.dart';

/// Field of the main directory that points to the photo's own directory.
const exifIfdTag = 0x8769;

/// Field of the main directory that points to the position.
const gpsIfdTag = 0x8825;

/// Original date.
const dateTimeOriginalTag = 0x9003;

/// Stars.
const ratingTag = 0x4746;

/// Description in the main directory.
const imageDescriptionTag = 0x010E;

/// Title, comment and keywords as Windows writes them, in UTF-16.
const xpTitleTag = 0x9C9B;

/// See [xpTitleTag].
const xpCommentTag = 0x9C9C;

/// See [xpTitleTag].
const xpKeywordsTag = 0x9C9E;

/// Comment of the user in the photo's own directory.
const userCommentTag = 0x9286;

const _maxEntries = 1000;

/// Reads the EXIF block [tiff], which starts with its byte order mark.
///
/// Throws a [FormatException] if the block is damaged.
PhotoMetadata readExif(Uint8List tiff) {
  final reader = _TiffReader(tiff);
  final main = reader.directory(reader.u32(4));
  final exif = reader.subDirectory(main, exifIfdTag);
  final gps = reader.subDirectory(main, gpsIfdTag);
  final date = reader.text(exif[dateTimeOriginalTag]);
  final position = validPosition(reader.degrees(gps[2], gps[1], 'S'), reader.degrees(gps[4], gps[3], 'W'));
  final rating = reader.integer(main[ratingTag]);
  final keywords = reader.wideText(main[xpKeywordsTag]);
  return PhotoMetadata(
    title: reader.wideText(main[xpTitleTag]),
    description:
        reader.anyText(main[imageDescriptionTag]) ??
        reader.wideText(main[xpCommentTag]) ??
        reader.comment(exif[userCommentTag]),
    tags: keywords == null ? null : distinctTags(keywords.split(';')),
    taken: date == null ? null : parsePhotoDate(date),
    latitude: position?.$1,
    longitude: position?.$2,
    rating: rating != null && rating >= 0 && rating <= 5 ? rating : null,
  );
}

/// Reads how a photo was taken from the EXIF block [tiff].
///
/// Throws a [FormatException] if the block is damaged.
CameraData readExifCameraData(Uint8List tiff) {
  final reader = _TiffReader(tiff);
  final main = reader.directory(reader.u32(4));
  final exif = reader.subDirectory(main, exifIfdTag);
  double? positive(int tag) => switch (reader.rational(exif[tag])) {
    final value? when value > 0 => value,
    _ => null,
  };
  final lens = reader.text(exif[0xA434])?.trim();
  final iso = reader.integer(exif[0x8827]);
  final flash = reader.integer(exif[0x9209]);
  final equivalent = reader.integer(exif[0xA405]);
  return CameraData(
    camera: cameraName(reader.text(main[0x010F]), reader.text(main[0x0110])),
    lens: lens == null || lens.isEmpty ? null : lens,
    exposureMode: switch ((reader.integer(exif[0x8822]), reader.integer(exif[0xA402]))) {
      (_, 2) => ExposureMode.bracket,
      (1, _) => ExposureMode.manual,
      (3, _) => ExposureMode.aperturePriority,
      (4, _) => ExposureMode.shutterPriority,
      (_, 1) => ExposureMode.manual,
      (_, 0) || (2 || 5 || 6 || 7 || 8, _) => ExposureMode.auto,
      _ => null,
    },
    iso: iso == null || iso <= 0 ? null : iso,
    compensation: reader.rational(exif[0x9204]),
    aperture: positive(0x829D),
    shutter: positive(0x829A),
    focalLength: positive(0x920A),
    focalLength35mm: equivalent == null || equivalent <= 0 ? null : equivalent,
    flashFired: flash == null ? null : flash & 1 == 1,
    isWhiteBalanceAuto: switch (reader.integer(exif[0xA403])) {
      0 => true,
      1 => false,
      _ => null,
    },
    metering: switch (reader.integer(exif[0x9207])) {
      1 => MeteringMode.average,
      2 => MeteringMode.centreWeighted,
      3 => MeteringMode.spot,
      4 => MeteringMode.multiSpot,
      5 => MeteringMode.pattern,
      6 => MeteringMode.partial,
      _ => null,
    },
  );
}

typedef _Entry = ({int type, int count, int offset});

class _TiffReader {
  _TiffReader(Uint8List bytes) : _data = ByteData.sublistView(bytes), _endian = _order(bytes);

  final ByteData _data;
  final Endian _endian;

  static Endian _order(Uint8List bytes) {
    if (bytes.length < 8) throw const FormatException('EXIF block is too short');
    return switch ((bytes[0], bytes[1])) {
      (0x49, 0x49) => Endian.little,
      (0x4D, 0x4D) => Endian.big,
      _ => throw const FormatException('EXIF block has no byte order'),
    };
  }

  void _check(int offset, int count) {
    if (offset < 0 || count < 0 || offset + count > _data.lengthInBytes) {
      throw const FormatException('EXIF value lies outside its block');
    }
  }

  int u16(int offset) {
    _check(offset, 2);
    return _data.getUint16(offset, _endian);
  }

  int u32(int offset) {
    _check(offset, 4);
    return _data.getUint32(offset, _endian);
  }

  Map<int, _Entry> directory(int offset) {
    final count = u16(offset);
    if (count > _maxEntries) throw const FormatException('EXIF directory is too long');
    final entries = <int, _Entry>{};
    for (var at = offset + 2; at < offset + 2 + count * 12; at += 12) {
      final type = u16(at + 2);
      final length = u32(at + 4);
      final size = switch (type) {
        1 || 2 || 6 || 7 => 1,
        3 || 8 => 2,
        4 || 9 || 11 || 13 => 4,
        5 || 10 || 12 => 8,
        _ => 0,
      };
      if (size == 0) continue;
      entries[u16(at)] = (type: type, count: length, offset: size * length <= 4 ? at + 8 : u32(at + 8));
    }
    return entries;
  }

  Map<int, _Entry> subDirectory(Map<int, _Entry> parent, int tag) {
    final offset = integer(parent[tag]);
    return offset == null ? const {} : directory(offset);
  }

  int? integer(_Entry? entry) => switch (entry) {
    (type: 3, count: >= 1, :final offset) => u16(offset),
    (type: 4 || 13, count: >= 1, :final offset) => u32(offset),
    _ => null,
  };

  /// A fraction, with a sign if its type has one.
  double? rational(_Entry? entry) {
    if (entry == null || entry.type != 5 && entry.type != 10 || entry.count < 1) return null;
    var (numerator, denominator) = (u32(entry.offset), u32(entry.offset + 4));
    if (entry.type == 10) (numerator, denominator) = (numerator.toSigned(32), denominator.toSigned(32));
    return denominator == 0 ? null : numerator / denominator;
  }

  String? text(_Entry? entry) {
    if (entry == null || entry.type != 2) return null;
    _check(entry.offset, entry.count);
    final codes = Uint8List.sublistView(_data, entry.offset, entry.offset + entry.count);
    return String.fromCharCodes(codes.takeWhile((code) => code != 0));
  }

  Uint8List? _bytes(_Entry? entry) {
    if (entry == null || !const [1, 2, 7].contains(entry.type)) return null;
    _check(entry.offset, entry.count);
    return Uint8List.sublistView(_data, entry.offset, entry.offset + entry.count);
  }

  /// A text for people. EXIF asks for ASCII, but UTF-8 and Latin-1 are common.
  String? anyText(_Entry? entry) => switch (_bytes(entry)) {
    final bytes? => _meaningful(_decode(bytes)),
    null => null,
  };

  /// A text in UTF-16, always little-endian.
  String? wideText(_Entry? entry) => switch (_bytes(entry)) {
    final bytes? => _meaningful(_decodeWide(bytes, Endian.little)),
    null => null,
  };

  /// A text after 8 bytes that name its encoding.
  String? comment(_Entry? entry) {
    final bytes = _bytes(entry);
    if (bytes == null || bytes.length <= 8) return null;
    final text = Uint8List.sublistView(bytes, 8);
    return switch (latin1.decode(Uint8List.sublistView(bytes, 0, 8)).replaceAll('\u0000', '')) {
      'ASCII' => _meaningful(_decode(text)),
      'UNICODE' => _meaningful(_decodeWide(text, _endian)),
      _ => null,
    };
  }

  static String? _meaningful(String text) {
    final end = text.indexOf('\u0000');
    final trimmed = (end < 0 ? text : text.substring(0, end)).trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _decode(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  static String _decodeWide(Uint8List bytes, Endian endian) {
    final data = ByteData.sublistView(bytes);
    return String.fromCharCodes([for (var i = 0; i + 1 < bytes.length; i += 2) data.getUint16(i, endian)]);
  }

  double? degrees(_Entry? entry, _Entry? reference, String negative) {
    if (entry == null || entry.type != 5 || entry.count < 1) return null;
    final direction = text(reference);
    if (direction == null || direction.isEmpty) return null;
    var sum = 0.0;
    for (var i = 0; i < 3 && i < entry.count; i++) {
      final numerator = u32(entry.offset + i * 8);
      final denominator = u32(entry.offset + i * 8 + 4);
      if (denominator == 0 && numerator == 0 && i > 0) continue;
      if (denominator == 0) return null;
      sum += numerator / denominator / const [1, 60, 3600][i];
    }
    return direction.toUpperCase().startsWith(negative) ? -sum : sum;
  }
}
