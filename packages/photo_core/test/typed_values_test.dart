import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  test('15.1 degrees are accepted with sign or letter, EDT-4 anything else is refused', () {
    double? latitude(String text) => parseDegrees(text, isLatitude: true);
    double? longitude(String text) => parseDegrees(text, isLatitude: false);
    expect([
      for (final text in ['41.5', ' 41,5 ', '41.5 N', 'n41.5', '41.5°']) latitude(text),
    ], everyElement(41.5));
    expect([
      for (final text in ['-41.5', '41.5S', 'S 41.5', '−41.5']) latitude(text),
    ], everyElement(-41.5));
    expect(longitude('179.9 W'), -179.9);
    for (final bad in ['', 'x', '91', '-41 S', '41.5 E', '1e2', '41.5.1', '41 30']) {
      expect(latitude(bad), isNull, reason: bad);
    }
    expect(longitude('181'), isNull);
  });

  test('a position pasted into one field is split', () {
    expect(splitPosition('41.5, 2.1'), ('41.5', '2.1'));
    expect(splitPosition('41.5 N 2.1 E'), ('41.5 N', '2.1 E'));
    expect(splitPosition('-41.5;-2.1'), ('-41.5', '-2.1'));
    expect(splitPosition('41.5,2.1'), ('41.5', '2.1'));
    expect(splitPosition('41,5'), isNull);
    expect(splitPosition('41.5'), isNull);
    expect(splitPosition('41.5 N'), isNull);
  });

  test('15.1 dates are accepted with or without time, EDT-4 impossible ones are refused', () {
    expect(parseTypedDate('2024-05-17 12:30:45'), DateTime.utc(2024, 5, 17, 12, 30, 45));
    expect(parseTypedDate(' 2024-05-17  12:30 '), DateTime.utc(2024, 5, 17, 12, 30));
    expect(parseTypedDate('2024-05-17'), DateTime.utc(2024, 5, 17));
    for (final bad in ['', '17.05.2024', '2024-02-30', '2024-05-17 25:00', '2024-05-17 12', '2024-05-17 12:30 x']) {
      expect(parseTypedDate(bad), isNull, reason: bad);
    }
  });
}
