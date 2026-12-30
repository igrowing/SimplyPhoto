import 'package:flutter_test/flutter_test.dart';

import '../../tool/coverage_report.dart';

void main() {
  test('a line that both test runs saw is counted once, under one path', () {
    final hits = <String, Map<int, int>>{};
    addLcov(hits, 'SF:packages/photo_core/lib/a.dart\nDA:1,0\nDA:2,0\nend_of_record\n', root: '/work');
    addLcov(hits, 'SF:/work/packages/photo_core/lib/a.dart\nDA:1,3\n', root: '/work', package: 'packages/photo_core');
    addLcov(hits, 'SF:lib\\b.dart\nDA:5,1\n', root: r'D:\work', package: 'packages/photo_core');
    expect(hits, {
      'packages/photo_core/lib/a.dart': {1: 3, 2: 0},
      'packages/photo_core/lib/b.dart': {5: 1},
    });
    expect(countOf(hits['packages/photo_core/lib/a.dart'] ?? const {}), (hit: 1, lines: 2));
  });

  const source = '''
int twice(int a) => a * 2;

/// A class.
class Box {
  Box.empty();

  @override
  String toString() {
    String inner() => 'box';
    return inner();
  }

  int get size => 0;
}
''';

  test('finds functions, constructors and methods with their lines, inner functions belong to theirs', () {
    expect(membersOf(source), [
      (type: '', name: 'twice', first: 1, last: 1),
      (type: 'Box', name: 'constructor empty', first: 5, last: 5),
      (type: 'Box', name: 'toString', first: 8, last: 11),
      (type: 'Box', name: 'get size', first: 13, last: 13),
    ]);
  });

  test('the start page keeps the tree beside the chosen file', () {
    final page = indexPage('Coverage', '<a href="files/lib/a.dart.html" target="file">a.dart</a>');
    expect(page, contains('<nav>'));
    expect(page, contains('<iframe name="file"'));
    expect(page, contains('target="file">a.dart</a>'));
  });

  test('the page of a file shows its classes and methods and marks the lines', () {
    final page = filePage('lib/box.dart', source, const {1: 0, 9: 1, 10: 1});
    expect(page, contains('<b>Box</b>'));
    expect(page, contains('toString</a></td><td><span class="high">100.0 %</span> <small>2 of 2'));
    expect(page, contains('<span id="L1" class="missed">'));
    // A member without a line that could run is not listed.
    expect(page, isNot(contains('get size</a>')));
  });

  test('the badge rounds down and takes the colour of its share', () {
    expect(badge((hit: 799, lines: 1000)), allOf(contains('>79%<'), contains('#a60')));
    expect(badge((hit: 4, lines: 5)), allOf(contains('>80%<'), contains('#2a7d2a')));
    expect(badge((hit: 0, lines: 0)), allOf(contains('>0%<'), contains('#c33')));
  });
}
