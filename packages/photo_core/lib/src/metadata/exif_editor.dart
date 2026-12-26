import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/src/metadata/exif.dart';

const _byte = 1;
const _ascii = 2;
const _short = 3;
const _long = 4;
const _rational = 5;
const _undefined = 7;

/// A field of an EXIF directory.
class _Field {
  _Field(this.tag, this.type, this.count, this.value);

  final int tag;
  final int type;
  final int count;

  /// The four bytes after the count: the value itself or its place.
  Uint8List value;
}

typedef _New = ({int type, int count, Uint8List bytes});

/// Changes fields of an EXIF block without moving anything that is in it, so that fields the app does not know, such as
/// maker notes with places relative to the start of the block, stay valid (`EDT-15`).
class ExifEditor {
  /// Edits a copy of [tiff], or a new empty block.
  ///
  /// Throws a [FormatException] if the block is damaged.
  ExifEditor(Uint8List? tiff)
    : _bytes = tiff == null ? Uint8List.fromList(_empty) : Uint8List.fromList(tiff),
      _endian = tiff != null && tiff.isNotEmpty && tiff[0] == 0x49 ? Endian.little : Endian.big {
    // Finds damage before anything is changed.
    readExif(_bytes);
  }

  /// `MM`, 42, main directory at 8 with no fields and no next one.
  static const _empty = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0];

  Uint8List _bytes;
  final Endian _endian;
  final _main = <int, _New?>{};
  final _photo = <int, _New?>{};
  final _gps = <int, _New?>{};

  ByteData get _data => ByteData.sublistView(_bytes);

  /// Sets the original date, or removes it.
  set taken(DateTime? date) {
    String two(int value) => '$value'.padLeft(2, '0');
    _photo[dateTimeOriginalTag] = date == null
        ? null
        : _text(
            '${'${date.year}'.padLeft(4, '0')}:${two(date.month)}:${two(date.day)} '
            '${two(date.hour)}:${two(date.minute)}:${two(date.second)}',
          );
  }

  /// Sets the position, or removes it. The height belonged to the old position and goes with it.
  set position((double, double)? place) {
    _gps.addAll({1: null, 2: null, 3: null, 4: null, 5: null, 6: null});
    if (place == null) return;
    final (latitude, longitude) = place;
    _gps.addAll({
      1: _text(latitude < 0 ? 'S' : 'N'),
      2: _degrees(latitude.abs()),
      3: _text(longitude < 0 ? 'W' : 'E'),
      4: _degrees(longitude.abs()),
    });
  }

  /// Sets the stars if the block has that field.
  set rating(int? stars) {
    if (!_has(_mainStart, ratingTag)) return;
    _main[ratingTag] = stars == null ? null : (type: _short, count: 1, bytes: _u16(stars));
  }

  /// Sets the title if the block has that field.
  set title(String? text) {
    if (_has(_mainStart, xpTitleTag)) _main[xpTitleTag] = text == null ? null : _wide(text);
  }

  /// Sets the description where the block has it. A comment beside it stays, unless the description is erased: then the
  /// comment would take its place.
  void setDescription(String? text, {required String? old}) {
    final hasField = _has(_mainStart, imageDescriptionTag);
    if (hasField) _main[imageDescriptionTag] = text == null ? null : _text(text);
    final isComment = !hasField && readExif(_bytes).description == old;
    if (_has(_mainStart, xpCommentTag) && (text == null || isComment)) {
      _main[xpCommentTag] = text == null ? null : _wide(text);
    }
    if (text == null && _has(_photoStart, userCommentTag)) _photo[userCommentTag] = null;
  }

  /// Sets the tags if the block has a field for them.
  set tags(List<String> tags) {
    if (_has(_mainStart, xpKeywordsTag)) _main[xpKeywordsTag] = tags.isEmpty ? null : _wide(tags.join(';'));
  }

  /// The changed block.
  Uint8List finish() {
    if (_photo.isNotEmpty) {
      final start = _photoStart;
      if (start != null) {
        _setPlace(exifIfdTag, start, _change(start, _photo));
      } else if (_photo.values.any((field) => field != null)) {
        _photo[0x9000] = (type: _undefined, count: 4, bytes: latin1.encode('0232'));
        _main[exifIfdTag] = (type: _long, count: 1, bytes: _u32(_change(null, _photo)));
      }
    }
    if (_gps.isNotEmpty) {
      final start = _gpsStart;
      if (start != null) {
        _setPlace(gpsIfdTag, start, _change(start, _gps));
      } else if (_gps.values.any((field) => field != null)) {
        _gps[0] = (type: _byte, count: 4, bytes: Uint8List.fromList([2, 3, 0, 0]));
        _main[gpsIfdTag] = (type: _long, count: 1, bytes: _u32(_change(null, _gps)));
      }
    }
    if (_main.isNotEmpty) {
      final start = _mainStart;
      final place = _change(start, _main);
      if (place != start) _data.setUint32(4, place, _endian);
    }
    return _bytes;
  }

  int get _mainStart => _data.getUint32(4, _endian);
  int? get _photoStart => _place(exifIfdTag);
  int? get _gpsStart => _place(gpsIfdTag);

  int? _place(int tag) => switch (_fields(_mainStart).where((field) => field.tag == tag).lastOrNull) {
    _Field(:final value, type: _long || 13) => ByteData.sublistView(value).getUint32(0, _endian),
    _ => null,
  };

  void _setPlace(int tag, int old, int place) {
    if (place != old) _main[tag] = (type: _long, count: 1, bytes: _u32(place));
  }

  bool _has(int? directory, int tag) => directory != null && _fields(directory).any((field) => field.tag == tag);

  List<_Field> _fields(int start) {
    final data = _data;
    if (start + 2 > _bytes.length || start + 2 + data.getUint16(start, _endian) * 12 > _bytes.length) {
      throw const FormatException('EXIF directory lies outside its block');
    }
    return [
      for (var i = 0, at = start + 2; i < data.getUint16(start, _endian); i++, at += 12)
        _Field(
          data.getUint16(at, _endian),
          data.getUint16(at + 2, _endian),
          data.getUint32(at + 4, _endian),
          Uint8List.fromList(Uint8List.sublistView(_bytes, at + 8, at + 12)),
        ),
    ];
  }

  /// Changes the directory at [start], or writes a new one. Returns its place.
  int _change(int? start, Map<int, _New?> changes) {
    final old = start == null ? <_Field>[] : _fields(start);
    final next = start == null ? 0 : _nextOf(start, old.length);
    final fields = [
      for (final field in old)
        if (!changes.containsKey(field.tag)) field,
    ];
    for (final MapEntry(key: tag, value: change) in changes.entries) {
      if (change == null) continue;
      final before = old.where((field) => field.tag == tag).lastOrNull;
      final field = _Field(tag, change.type, change.count, Uint8List(4));
      if (change.bytes.length <= 4) {
        field.value.setAll(0, change.bytes);
      } else {
        final place = before == null ? null : _reusable(before, change.bytes.length, old);
        if (place != null) _bytes.setAll(place, change.bytes);
        field.value = _u32(place ?? _append(change.bytes));
      }
      final index = fields.indexWhere((other) => other.tag > tag);
      fields.insert(index < 0 ? fields.length : index, field);
    }
    final directory = BytesBuilder()..add(_u16(fields.length));
    for (final field in fields) {
      directory
        ..add(_u16(field.tag))
        ..add(_u16(field.type))
        ..add(_u32(field.count))
        ..add(field.value);
    }
    directory.add(_u32(next));
    final bytes = directory.toBytes();
    if (start == null || fields.length > old.length) return _append(bytes);
    final end = math.min(start + 2 + old.length * 12 + 4, _bytes.length);
    // Without a "next" at the end of the block there is no room for one.
    final length = math.min(bytes.length, end - start);
    _bytes
      ..fillRange(start, end, 0)
      ..setAll(start, Uint8List.sublistView(bytes, 0, length));
    return start;
  }

  int _nextOf(int start, int count) {
    final at = start + 2 + count * 12;
    return at + 4 <= _bytes.length ? _data.getUint32(at, _endian) : 0;
  }

  /// Where the value of [field] lies, if [length] bytes fit there and no other field of the directory uses the place.
  int? _reusable(_Field field, int length, List<_Field> all) {
    final (start, size) = _extent(field);
    if (size <= 4 || length > size || start + size > _bytes.length) return null;
    final isShared = all.any((other) {
      if (identical(other, field)) return false;
      final (otherStart, otherSize) = _extent(other);
      return otherSize > 4 && otherStart < start + size && start < otherStart + otherSize;
    });
    if (isShared) return null;
    _bytes.fillRange(start, start + size, 0);
    return start;
  }

  (int, int) _extent(_Field field) {
    final unit = switch (field.type) {
      1 || 2 || 6 || 7 => 1,
      3 || 8 => 2,
      4 || 9 || 11 || 13 => 4,
      _ => 8,
    };
    return (ByteData.sublistView(field.value).getUint32(0, _endian), unit * field.count);
  }

  /// Adds [bytes] at an even place at the end.
  int _append(Uint8List bytes) {
    final place = _bytes.length + _bytes.length % 2;
    _bytes = Uint8List(place + bytes.length)
      ..setAll(0, _bytes)
      ..setAll(place, bytes);
    return place;
  }

  Uint8List _u16(int value) => Uint8List(2)..buffer.asByteData().setUint16(0, value, _endian);
  Uint8List _u32(int value) => Uint8List(4)..buffer.asByteData().setUint32(0, value, _endian);

  static _New _text(String text) {
    final bytes = Uint8List.fromList([...utf8.encode(text), 0]);
    return (type: _ascii, count: bytes.length, bytes: bytes);
  }

  static _New _wide(String text) {
    final units = [...text.codeUnits, 0];
    final data = ByteData(units.length * 2);
    for (final (i, unit) in units.indexed) {
      data.setUint16(i * 2, unit, Endian.little);
    }
    return (type: _byte, count: data.lengthInBytes, bytes: data.buffer.asUint8List());
  }

  /// Whole degrees and minutes, and seconds to a ten-thousandth, which is 3 mm.
  _New _degrees(double value) {
    const unit = 10000;
    final all = (value * 3600 * unit).round();
    final data = ByteData(24);
    for (final (i, part) in [all ~/ (3600 * unit), 1, all ~/ (60 * unit) % 60, 1, all % (60 * unit), unit].indexed) {
      data.setUint32(i * 4, part, _endian);
    }
    return (type: _rational, count: 3, bytes: data.buffer.asUint8List());
  }
}
