import 'dart:convert';
import 'dart:typed_data';

/// A crash in machine code, without what was in the memory.
typedef NativeCrash = ({String error, String trace});

/// Reads what Android 12 and newer keeps about a crash in machine code, a "tombstone".
///
/// It also holds parts of the memory, open files and log messages. Only the signal and the functions of the thread that
/// crashed are taken, as the rest may tell about photos (`STA-6`). Throws a [FormatException].
NativeCrash readNativeCrash(Uint8List bytes) {
  var (thread, signal, code) = (0, 'Native crash', '');
  final threads = <int, Uint8List>{};
  for (final (number, value) in _fields(bytes)) {
    switch ((number, value)) {
      case (6, final int id):
        thread = id;
      case (10, final Uint8List message):
        for (final field in _fields(message)) {
          if (field case (2, final Uint8List name)) signal = _text(name);
          if (field case (4, final Uint8List name)) code = _text(name);
        }
      case (16, final Uint8List entry):
        var (id, content) = (0, Uint8List(0));
        for (final field in _fields(entry)) {
          if (field case (1, final int key)) id = key;
          if (field case (2, final Uint8List value)) content = value;
        }
        threads[id] = content;
    }
  }
  final frames = [
    for (final field in _fields(threads[thread] ?? Uint8List(0)))
      if (field case (4, final Uint8List frame)) _frame(frame),
  ];
  return (
    error: code.isEmpty ? signal : '$signal ($code)',
    trace: [for (final (i, frame) in frames.indexed) '#${'$i'.padLeft(2, '0')} $frame'].join('\n'),
  );
}

String _frame(Uint8List bytes) {
  var (address, offset, function, file, build) = (0, 0, '', '', '');
  for (final field in _fields(bytes)) {
    switch (field) {
      case (1, final int value):
        address = value;
      case (4, final Uint8List value):
        function = _text(value);
      case (5, final int value):
        offset = value;
      case (6, final Uint8List value):
        // Without the folder, which may be anywhere.
        file = _text(value).split(RegExp('[/!]')).last;
      case (8, final Uint8List value):
        build = _text(value);
    }
  }
  return [
    'pc ${address.toRadixString(16).padLeft(8, '0')}',
    file,
    if (function.isNotEmpty) '($function+$offset)',
    if (build.isNotEmpty) '(BuildId: $build)',
  ].join('  ');
}

String _text(Uint8List bytes) => utf8.decode(bytes, allowMalformed: true);

/// The fields of a message in the format of Protocol Buffers: numbers as [int], everything else as bytes.
Iterable<(int, Object)> _fields(Uint8List bytes) sync* {
  var at = 0;
  int number() {
    var (value, shift) = (0, 0);
    while (true) {
      if (at >= bytes.length || shift > 63) throw const FormatException('A number has no end');
      final byte = bytes[at++];
      value |= (byte & 0x7F) << shift;
      if (byte < 0x80) return value;
      shift += 7;
    }
  }

  Uint8List take(int length) {
    if (length < 0 || length > bytes.length - at) throw const FormatException('A field is longer than its message');
    return Uint8List.sublistView(bytes, at, at += length);
  }

  while (at < bytes.length) {
    final tag = number();
    yield (
      tag >> 3,
      switch (tag & 7) {
        0 => number(),
        1 => take(8),
        2 => take(number()),
        5 => take(4),
        final other => throw FormatException('Unknown type of field: $other'),
      },
    );
  }
}

/// The part about the main thread in what Android writes about an app that did not react. Empty if there is none.
String mainThreadOf(String trace) {
  final start = trace.indexOf('"main"');
  if (start < 0) return '';
  final end = trace.indexOf(RegExp(r'\n\s*\n'), start);
  final lines = trace.substring(start, end < 0 ? null : end).split('\n');
  // The lines between tell about locks and addresses in the memory.
  return [
    for (final line in lines.map((line) => line.trim()))
      if (line.startsWith('at ') || line.startsWith('native: ')) line.replaceAll(RegExp(r'/[^\s(!]*[/!]'), ''),
  ].join('\n');
}
