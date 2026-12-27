import 'package:flutter_test/flutter_test.dart';

/// Fails if [work] takes [limit] or more in each of up to 5 runs.
///
/// Tests that run beside it can slow a single run down several times. A slow function stays slow in every run.
Future<void> expectWithin(Duration limit, Future<void> Function() work) async {
  var fastest = const Duration(days: 1);
  for (var run = 0; run < 5 && fastest >= limit; run++) {
    final watch = Stopwatch()..start();
    await work();
    if (watch.elapsed < fastest) fastest = watch.elapsed;
  }
  expect(fastest, lessThan(limit));
}
