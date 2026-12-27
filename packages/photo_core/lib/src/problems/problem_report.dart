import 'dart:convert';

import 'package:photo_core/src/text_format.dart';

/// How many reports are kept (`STA-6`).
const mostReports = 5;

/// A report is shared as a text, which must not be endless.
const _longestTrace = 20000;

/// What went wrong.
enum ProblemKind {
  /// An error ended the app.
  crash,

  /// The system ended the app because it did not react any more.
  notResponding,

  /// The app went on, but something may have been missing or not done.
  error;

  /// Whether the user saw the app close.
  bool get closedApp => this != error;
}

/// What is known about a crash. Never the name, path, position, tag or search word of a photo (`STA-6`).
class ProblemReport {
  /// Creates a report. A very long [trace] is cut.
  ProblemReport({
    required this.time,
    required this.kind,
    required this.error,
    required String trace,
    required this.app,
    required this.system,
    required this.phone,
  }) : trace = trace.length > _longestTrace ? '${trace.substring(0, _longestTrace)}\n...' : trace;

  /// Reads a report that was stored with [encode]. Throws a [FormatException].
  factory ProblemReport.decode(String text) {
    final json = jsonDecode(text);
    if (json case {
      'version': 1,
      'time': final int time,
      'kind': final String kind,
      'error': final String error,
      'trace': final String trace,
      'app': final String app,
      'system': final String system,
      'phone': final String phone,
    }) {
      return ProblemReport(
        time: DateTime.fromMillisecondsSinceEpoch(time),
        kind: ProblemKind.values.asNameMap()[kind] ?? (throw const FormatException('Unknown kind of report')),
        error: error,
        trace: trace,
        app: app,
        system: system,
        phone: phone,
      );
    }
    throw const FormatException('Not a report');
  }

  /// When it happened, in the time of the phone.
  final DateTime time;

  /// What went wrong.
  final ProblemKind kind;

  /// Type of the error, and its message if that cannot contain anything private.
  final String error;

  /// The technical trace.
  final String trace;

  /// Version of the app.
  final String app;

  /// Version of the system.
  final String system;

  /// Model of the phone.
  final String phone;

  /// The report as it is stored.
  String encode() => jsonEncode({
    'version': 1,
    'time': time.millisecondsSinceEpoch,
    'kind': kind.name,
    'error': error,
    'trace': trace,
    'app': app,
    'system': system,
    'phone': phone,
  });

  /// The report as it is shown and shared. [appName] comes first. For developers, so it is not translated.
  String describe(String appName) =>
      '$appName $app\n$system, $phone\n${formatDayAndTime(time)}\n\n$error\n${trace.trimRight()}\n';

  /// Whether both are about the same mistake in the app.
  bool isSameProblem(ProblemReport other) => error == other.error && trace == other.trace && app == other.app;
}
