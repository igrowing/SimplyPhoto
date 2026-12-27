import 'dart:typed_data';

/// How often each value occurs in a photo, for red, green, blue and brightness (`DET-9`).
class Histogram {
  /// Creates a histogram from lists of 256 counts.
  const Histogram({required this.red, required this.green, required this.blue, required this.brightness});

  /// Counts the pixels of [rgba], four bytes each. Transparent pixels do not count.
  factory Histogram.of(Uint8List rgba) {
    if (rgba.isEmpty || rgba.length % 4 != 0) {
      throw ArgumentError.value(rgba.length, 'rgba', 'must hold four bytes for each pixel');
    }
    final (red, green, blue, brightness) = (Uint32List(256), Uint32List(256), Uint32List(256), Uint32List(256));
    for (var i = 0; i < rgba.length; i += 4) {
      if (rgba[i + 3] == 0) continue;
      final (r, g, b) = (rgba[i], rgba[i + 1], rgba[i + 2]);
      red[r]++;
      green[g]++;
      blue[b]++;
      // Weights of Rec. 709 in 1/65536. They add up to exactly 1.
      brightness[(13933 * r + 46871 * g + 4732 * b) >> 16]++;
    }
    return Histogram(red: red, green: green, blue: blue, brightness: brightness);
  }

  /// Counts of red.
  final Uint32List red;

  /// Counts of green.
  final Uint32List green;

  /// Counts of blue.
  final Uint32List blue;

  /// Counts of brightness.
  final Uint32List brightness;

  /// The height the [shown] curves are drawn against, so that the highest of them fills it (`DET-9`). Pure black and
  /// white are left out, as they often dwarf the rest.
  int peakOf(Iterable<Uint32List> shown) {
    var highest = 0;
    for (final curve in shown) {
      for (var i = 1; i < 255; i++) {
        if (curve[i] > highest) highest = curve[i];
      }
    }
    if (highest > 0) return highest;
    for (final curve in shown) {
      for (final count in [curve.first, curve.last]) {
        if (count > highest) highest = count;
      }
    }
    return highest;
  }
}
