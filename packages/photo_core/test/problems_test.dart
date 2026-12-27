import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

List<int> _number(int value) => [for (; value >= 0x80; value >>= 7) value & 0x7F | 0x80, value];

List<int> _int(int field, int value) => [..._number(field << 3), ..._number(value)];

List<int> _bytes(int field, List<int> value) => [..._number(field << 3 | 2), ..._number(value.length), ...value];

List<int> _text(int field, String value) => _bytes(field, utf8.encode(value));

ProblemReport _report({String error = 'StateError', String trace = '#0 main', String app = '1.0.0+1'}) => ProblemReport(
  time: DateTime(2026, 12, 27, 9, 5, 7),
  kind: ProblemKind.crash,
  error: error,
  trace: trace,
  app: app,
  system: 'Android 16',
  phone: 'Google Pixel 8',
);

void main() {
  test('STA-6 a report is stored and shown with its error, trace, time, versions and model', () {
    final report = ProblemReport.decode(_report().encode());
    expect(
      report.describe('SimplyPhoto'),
      'SimplyPhoto 1.0.0+1\nAndroid 16, Google Pixel 8\n2026-12-27 09:05:07\n\nStateError\n#0 main\n',
    );
    expect(report.kind, ProblemKind.crash);
    expect([for (final kind in ProblemKind.values) kind.closedApp], [true, true, false]);
  });

  test('STA-6 a damaged report is refused, a very long trace is cut', () {
    for (final text in ['', '{}', '[1]', _report().encode().replaceFirst('crash', 'other')]) {
      expect(() => ProblemReport.decode(text), throwsFormatException, reason: text);
    }
    expect(_report(trace: 'x' * 50000).trace.length, lessThan(21000));
  });

  test('STA-6 the same mistake is recognized', () {
    expect(_report().isSameProblem(_report()), isTrue);
    expect(_report().isSameProblem(_report(trace: '#0 other')), isFalse);
    expect(_report().isSameProblem(_report(app: '1.0.1+1')), isFalse);
  });

  group('STA-6 an error is described', () {
    Object errorOf(void Function() work) {
      try {
        work();
      }
      // Errors of Dart are what is tested.
      // ignore: avoid_catches_without_on_clauses
      catch (e) {
        return e;
      }
      throw StateError('No error');
    }

    test('without what its message quotes', () {
      final errors = [
        const FormatException('Bad', '/DCIM/Anna.jpg 45.1'),
        Exception('Anna.jpg'),
        StateError('Anna.jpg'),
        ArgumentError.value('Anna.jpg', 'name', 'Anna'),
        RangeError.value(3, 'Anna', 'Anna'),
        errorOf(() => int.parse('Anna')),
      ];
      for (final error in errors) {
        expect(safeError(error), isNot(contains('Anna')));
        expect(safeError(error), contains('${error.runtimeType}'));
      }
      expect(safeError(Exception('Anna'), code: 'SecurityException'), endsWith(': SecurityException'));
    });

    test('with the message if that tells only about the code', () {
      const Object? nothing = null;
      expect(safeError(errorOf(() => nothing as String)), contains("'Null'"));
      expect(safeError(errorOf(() => [1, 2][5])), endsWith(': 5, not in 0..1'));
      expect(safeError(errorOf(() => RangeError.checkValueInInterval(9, 1, 4, 'Anna'))), 'RangeError: 9, not in 1..4');
    });
  });

  test('STA-6 of a crash in machine code only the signal and the functions are taken', () {
    List<int> frame(int address, String function, String file) => _bytes(4, [
      ..._int(1, address),
      ..._int(3, 1 << 40),
      ..._text(4, function),
      ..._int(5, 12),
      ..._text(6, file),
      ..._text(8, 'abc'),
    ]);
    List<int> thread(int id, List<int> content) => _bytes(16, [..._int(1, id), ..._bytes(2, content)]);
    final tombstone = Uint8List.fromList([
      ..._int(5, 100),
      ..._int(6, 222),
      ..._text(9, 'Anna'),
      ..._bytes(10, [..._int(1, 11), ..._text(2, 'SIGSEGV'), ..._text(4, 'SEGV_MAPERR')]),
      ..._text(14, 'Anna.jpg'),
      ...thread(100, frame(1, 'other', '/lib/other.so')),
      ...thread(222, [
        ..._text(2, 'Anna'),
        ...frame(0x1234, 'draw', '/data/app/x/base.apk!libmap.so'),
        ...frame(0x5678, '', '/Anna/libc.so'),
      ]),
      ..._text(18, 'Anna'),
    ]);
    final (:error, :trace) = readNativeCrash(tombstone);
    expect(error, 'SIGSEGV (SEGV_MAPERR)');
    expect(
      trace,
      '#00 pc 00001234  libmap.so  (draw+12)  (BuildId: abc)\n'
      '#01 pc 00005678  libc.so  (BuildId: abc)',
    );
    expect(() => readNativeCrash(Uint8List.sublistView(tombstone, 0, tombstone.length - 2)), throwsFormatException);
    expect(readNativeCrash(Uint8List(0)), (error: 'Native crash', trace: ''));
  });

  test('STA-6 of an app that did not react only the main thread is taken', () {
    const text =
        'Cmd line: app\n\n"Signal" daemon\n  at a.b(X.java:1)\n\n'
        '"main" prio=5 tid=1 Sleeping\n  | group="main" sCount=1\n'
        '  native: #00 pc 0004  /apex/lib64/libc.so (syscall+28)\n'
        '  at java.lang.Thread.sleep(Native method)\n  - sleeping on <0x01>\n  at a.Main.wait(Main.kt:4)\n\n'
        '"other"\n  at c.d(Y.java:2)\n';
    expect(
      mainThreadOf(text),
      'native: #00 pc 0004  libc.so (syscall+28)\nat java.lang.Thread.sleep(Native method)\nat a.Main.wait(Main.kt:4)',
    );
    expect(mainThreadOf('nothing'), '');
  });
}
