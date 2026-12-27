import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/problem_reports.dart';

import '../fakes.dart';

void main() {
  late FakeProblemSource source;
  late ProblemReports problems;

  setUp(() {
    source = FakeProblemSource();
    problems = ProblemReports(source);
  });

  ProblemReport report(int day, {ProblemKind kind = ProblemKind.crash}) => ProblemReport(
    time: DateTime(2026, 12, day),
    kind: kind,
    error: 'Error $day',
    trace: '',
    app: '1',
    system: '',
    phone: '',
  );

  void keep(ProblemReport report) => source.files['${report.time.millisecondsSinceEpoch}.json'] = report.encode();

  List<String> kept() => [for (final report in problems.reports) report.error];

  test('STA-6 the last 5 reports are kept, crashes rather than errors', () async {
    for (var day = 1; day <= 6; day++) {
      keep(report(day, kind: day == 4 ? ProblemKind.error : ProblemKind.crash));
    }
    await problems.load();
    expect(kept(), ['Error 6', 'Error 5', 'Error 3', 'Error 2', 'Error 1']);
    keep(report(7));
    problems = ProblemReports(source);
    await problems.load();
    expect(kept(), ['Error 7', 'Error 6', 'Error 5', 'Error 3', 'Error 2']);
    expect(source.files, hasLength(6));
  });

  test('STA-6 a crash the app could not notice is taken from the system, once', () async {
    source.exits = [
      (
        time: DateTime(2026, 12, 3),
        isNative: false,
        description: 'Input dispatching timed out (Anna.jpg)',
        trace: utf8.encode('"main" prio=5\n  at a.b(X.java:1)\n'),
      ),
      (time: DateTime(2026, 12, 4), isNative: true, description: null, trace: Uint8List.fromList([0xFF])),
    ];
    await problems.load();
    expect(kept(), ['Native crash', 'Not responding: Input dispatching timed out']);
    expect(problems.reports.last.trace, 'at a.b(X.java:1)');
    problems = ProblemReports(source);
    await problems.load();
    expect(kept(), hasLength(2));
  });

  test('STA-6 a report is kept on a phone that had none before', () async {
    await problems.load();
    await problems.record(StateError('a'), StackTrace.current);
    expect(kept(), ['StateError']);
    expect(source.files, hasLength(2));
  });

  test('ABO-2 the version is shown without the build number, which a report keeps', () async {
    expect(await problems.appVersion(), '1.0.0');
    await problems.record(StateError('a'), StackTrace.current);
    expect(problems.reports.single.app, '1.0.0 (1)');
  });

  test('STA-6 the version is that of the start before the crash', () async {
    source.files['state.json'] = '{"offered":0,"exits":0,"app":"0.9.0 (1)"}';
    source.exits = [(time: DateTime(2026, 12, 4), isNative: true, description: null, trace: null)];
    await problems.load();
    expect(problems.reports.single.app, '0.9.0 (1)');
  });

  test('STA-6 an error that nobody handled is kept without its message, one in each run', () async {
    await problems.record(PlatformException(code: 'IOException', message: 'Anna.jpg'), StackTrace.current);
    await problems.record(StateError('Anna.jpg'), StackTrace.current);
    expect(kept(), ['PlatformException: IOException']);
    expect(source.files.values.join(), isNot(contains('Anna')));
  });

  test('STA-6 the same error is not kept again', () async {
    final stack = StackTrace.fromString('#0 main');
    await problems.record(StateError('a'), stack);
    problems = ProblemReports(source);
    await problems.record(StateError('b'), stack);
    expect(kept(), ['StateError']);
  });

  test('STA-7 a crash is offered once, an error the app survived never', () async {
    keep(report(1));
    keep(report(2));
    keep(report(3, kind: ProblemKind.error));
    expect((await problems.takeNewCrash())?.error, 'Error 2');
    expect(await problems.takeNewCrash(), isNull);
    problems = ProblemReports(source);
    expect(await problems.takeNewCrash(), isNull);
  });

  test('STA-8 a report is deleted, and it is said when that fails', () async {
    keep(report(1));
    await problems.load();
    final only = problems.reports.single;
    expect(await problems.delete(only), isTrue);
    expect(await problems.delete(only), isTrue);
    expect(
      [problems.reports, source.files.keys],
      [
        isEmpty,
        ['state.json'],
      ],
    );
  });

  test('NFR-7 damaged files and a full phone do no harm', () async {
    source.files.addAll({'1.json': '{"version":1', 'state.json': '[]'});
    keep(report(2));
    await problems.load();
    expect(kept(), ['Error 2']);
    expect(source.files, isNot(contains('1.json')));
    source.isFull = true;
    await problems.record(StateError(''), StackTrace.empty);
    expect(kept(), ['Error 2']);
  });
}
