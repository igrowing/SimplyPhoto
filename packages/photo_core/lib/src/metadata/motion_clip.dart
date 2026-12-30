import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/src/metadata/byte_source.dart';
import 'package:photo_core/src/metadata/metadata_reader.dart';
import 'package:photo_core/src/metadata/xmp.dart';

/// Where the clip of a motion photo lies in its file (`VIE-31`).
class MotionClip {
  /// Creates a place.
  const MotionClip({required this.offset, required this.length});

  /// First byte of the clip, which is an MP4 file of its own.
  final int offset;

  /// Number of bytes.
  final int length;

  @override
  bool operator ==(Object other) => other is MotionClip && other.offset == offset && other.length == length;

  @override
  int get hashCode => Object.hash(offset, length);

  @override
  String toString() => 'MotionClip($offset, $length)';
}

const _maxBoxes = 1000;
const _maxTrailer = 64 * 1024;

/// Name and type of the clip in the trailer of Samsung.
const _samsungClip = 0x0A30;
final Uint8List _trailerStart = latin1.encode('SEFH');
final Uint8List _trailerEnd = latin1.encode('SEFT');

/// Huawei and Honor end their files with two text fields of 20 bytes. The last one is `LIVE_` and a number.
const _huaweiTrailer = 40;
final _huaweiNumber = RegExp(r'LIVE_(\d{1,10})');

/// Words in the XMP of motion photos, to leave all others alone.
final _motionWords = RegExp('MotionPhoto|MicroVideo');

/// Finds the clip inside a JPEG or HEIC (`VIE-35`), as Google, Samsung and Huawei phones store it.
/// `null` if there is none.
///
/// What a photo says about its clip may be out of date, so only a video that is really there counts. Throws a
/// [FormatException] if the file is damaged.
MotionClip? findMotionClip(ByteSource source) {
  if (source.length < 16) return null;
  if (_typeAt(source, 4) == 'ftyp') return _inBoxes(source) ?? _inTrailers(source);
  if (photoFormatOf(source) != PhotoFormat.jpeg) return null;
  final xmp = switch (readMetadataBlocks(source)?.xmp) {
    final block? => utf8.decode(block, allowMalformed: true),
    null => '',
  };
  if (_motionWords.hasMatch(xmp)) {
    try {
      final note = XmpPacket.parse(xmp).motion;
      // The owner or an editor switched the clip off.
      if (note.isMotion == false) return null;
      for (final distance in note.distances) {
        if (_clipAt(source, source.length - distance, source.length) case final clip?) return clip;
      }
    } on FormatException {
      // Damaged XMP says nothing. A trailer may.
    }
  }
  return _inTrailers(source);
}

MotionClip? _inTrailers(ByteSource source) => _inSamsungTrailer(source) ?? _inHuaweiTrailer(source);

String _typeAt(ByteSource source, int offset) => latin1.decode(source.read(offset, 4));

/// The boxes of an MP4 or HEIC from [start] on, as far as they are whole and end by [end].
Iterable<({String type, int start, int body, int end})> _boxes(ByteSource source, int start, int end) sync* {
  var at = start;
  for (var i = 0; i < _maxBoxes && at + 8 <= end; i++) {
    final head = ByteData.sublistView(source.read(at, 8));
    var size = head.getUint32(0);
    var body = at + 8;
    if (size == 1 && at + 16 <= end) {
      final large = ByteData.sublistView(source.read(at + 8, 8));
      size = large.getUint32(0) * 0x100000000 + large.getUint32(4);
      body += 8;
    } else if (size == 0) {
      // Reaches to the end of the file.
      size = end - at;
    }
    if (size < body - at || size > end - at) return;
    yield (type: _typeAt(source, at + 4), start: at, body: body, end: at + size);
    at += size;
  }
}

/// Boxes at the top of an MP4. Anything else after the clip is not part of it.
const _clipBoxes = {'ftyp', 'moov', 'mdat', 'free', 'skip', 'wide', 'meta', 'uuid', 'moof', 'mfra', 'sidx', 'udta'};

/// The clip that begins at [start], if there is one.
MotionClip? _clipAt(ByteSource source, int start, int end) {
  if (start <= 0 || start + 16 > end || _typeAt(source, start + 4) != 'ftyp') return null;
  final found = <String>{};
  var last = start;
  for (final box in _boxes(source, start, end).takeWhile((box) => _clipBoxes.contains(box.type))) {
    found.add(box.type);
    last = box.end;
  }
  // Cut off, or only the beginning of one.
  if (!found.containsAll(const {'moov', 'mdat'}) && !found.contains('moof')) return null;
  return MotionClip(offset: start, length: last - start);
}

/// HEIC has a box for the clip after those of the picture.
MotionClip? _inBoxes(ByteSource source) {
  for (final box in _boxes(source, 0, source.length)) {
    if (box.type == 'mpvd') return _clipAt(source, box.body, box.end);
  }
  return null;
}

/// Samsung ends its files with a list of named blocks. It tells how far each lies before the list.
MotionClip? _inSamsungTrailer(ByteSource source) {
  final end = ByteData.sublistView(source.read(source.length - 8, 8));
  if (!startsWith(Uint8List.sublistView(end, 4), _trailerEnd)) return null;
  final size = end.getUint32(0, Endian.little);
  final start = source.length - 8 - size;
  if (size < 12 || size > _maxTrailer || start < 0) return null;
  final list = source.read(start, size);
  if (!startsWith(list, _trailerStart)) return null;
  final data = ByteData.sublistView(list);
  final count = data.getUint32(8, Endian.little);
  for (var i = 0, at = 12; i < count && at + 12 <= size; i++, at += 12) {
    if (data.getUint16(at + 2, Endian.little) != _samsungClip) continue;
    final block = start - data.getUint32(at + 4, Endian.little);
    if (block < 0 || block + 8 > start) continue;
    // Two empty bytes, the type, the length of the name, the name, and then the clip.
    final name = ByteData.sublistView(source.read(block, 8)).getUint32(4, Endian.little);
    if (_clipAt(source, block + 8 + name, start) case final clip?) return clip;
  }
  return null;
}

/// The number of Huawei says how far before the trailer the clip begins. Some count from the end of the file, so that
/// is tried too. Huawei does not publish the format, so only a video that is really there counts.
MotionClip? _inHuaweiTrailer(ByteSource source) {
  if (source.length < _huaweiTrailer) return null;
  final text = latin1.decode(source.read(source.length - _huaweiTrailer, _huaweiTrailer));
  final distance = int.tryParse(_huaweiNumber.firstMatch(text)?.group(1) ?? '');
  if (distance == null) return null;
  for (final end in [source.length - _huaweiTrailer, source.length]) {
    if (_clipAt(source, end - distance, end) case final clip?) return clip;
  }
  return null;
}
