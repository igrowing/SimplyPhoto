import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/app/tab_trail.dart';

void main() {
  test('TAB-5 the way back has no tab twice and ends in the first one', () {
    final trail = TabTrail('a');
    expect(trail.previous, isNull);
    trail
      ..visit('b')
      ..visit('c');
    expect(trail.previous, 'b');
    trail.visit('b');
    expect(trail.previous, 'a');
    trail
      ..visit('c')
      ..visit('a');
    expect(trail.previous, isNull);
  });

  test('TAB-5, TAB-8 a tab that is not shown any more is left out', () {
    final trail = TabTrail('a')
      ..visit('c')
      ..visit('b')
      ..forget('c');
    expect(trail.previous, 'a');
  });
}
