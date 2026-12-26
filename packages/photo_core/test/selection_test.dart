import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  test('SEL-3 a long press selects up to the nearest selected photo, before it if two are equally far', () {
    (int, int) range(int index, Set<int> selected) => rangeToNearest(index, length: 10, isSelected: selected.contains);
    expect(range(5, {2}), (2, 5));
    expect(range(5, {9}), (5, 9));
    expect(range(5, {1, 7}), (5, 7));
    expect(range(5, {3, 7}), (3, 5));
    expect(range(5, {}), (5, 5));
    expect(range(0, {9}), (0, 9));
    expect(range(9, {0}), (0, 9));
  });
}
