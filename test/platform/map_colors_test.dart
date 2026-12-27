import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/platform/map_colors.dart';

double _contrast(Color a, Color b) {
  final (first, second) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

void main() {
  test('MAP-29 lines and names stand out from the land of the dark map', () {
    for (final MapEntry(key: layer, value: color) in darkMapLines.entries) {
      expect(_contrast(color, darkMapLand), greaterThan(3), reason: layer);
    }
    expect(_contrast(darkMapText, darkMapLand), greaterThan(7));
  });
}
