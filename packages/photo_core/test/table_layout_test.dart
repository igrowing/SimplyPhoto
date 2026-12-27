import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  List<String> rows(List<double> natural, {bool isPacked = true}) => [
    for (final row in arrangeCells(natural, 100, isPacked: isPacked))
      [for (final cell in row) '${cell.index}:${cell.span}'].join(' '),
  ];

  test('DET-11 cells stand below each other in equal columns, and each row is full', () {
    expect(rows([40, 45, 20, 10, 25, 24]), ['0:2 1:2', '2:1 3:1 4:1 5:1']);
    // A narrow cell moves up beside a wide one, and the last ones grow.
    expect(rows([40, 20, 45, 20]), ['0:2 1:1 3:1', '2:4']);
    expect(rows([20, 20]), ['0:2 1:2']);
    expect(rows([20, 20, 20]), ['0:1 1:1 2:2']);
    expect(rows([300, 20]), ['0:4', '1:4']);
    expect(rows(const []), isEmpty);
  });

  test('DET-11 two values that belong together share a row in halves', () {
    expect(rows([10, 20], isPacked: false), ['0:2 1:2']);
    expect(rows([60, 70], isPacked: false), ['0:2 1:2']);
    expect(rows([20, 300], isPacked: false), ['0:1 1:3']);
    expect(rows([20], isPacked: false), ['0:4']);
  });

  test('DET-11 fixed cells keep their columns, and the widest one fills the row', () {
    List<int> spans(List<int> wanted) => [for (final cell in fixedCells(wanted)) cell.span];
    expect(spans([1, 2, 1]), [1, 2, 1]);
    expect(spans([2, 1]), [3, 1]);
    expect(spans([1, 2]), [1, 3]);
    expect(spans([1, 1]), [3, 1]);
    expect(spans([1]), [4]);
    expect(() => fixedCells(const []), throwsArgumentError);
    expect(() => fixedCells(const [3, 2]), throwsArgumentError);
  });

  test('DET-11 lines break after a sign, not inside a word', () {
    expect(breakable('DCIM/Été_1.jpg').split('\u200B'), ['DCIM/', 'Été_', '1.', 'jpg']);
    expect(breakable('26 mm'), '26 mm');
  });

  test('DET-11 a date, a time and a number are never split', () {
    for (final value in ['2026-12-26 20:18:50', '41.76', '1,234']) {
      expect(breakable(value), value);
    }
  });
}
