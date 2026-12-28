import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_questions.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/problem_reports.dart';

/// Opens the system's share list with a text.
typedef ShareText = Future<void> Function(String text, {required String subject});

/// The reports that were kept after crashes (STA-8).
class ProblemReportsScreen extends StatelessWidget {
  /// Creates the screen.
  const ProblemReportsScreen({required this.problems, required this.onShare, super.key});

  /// Holds the reports.
  final ProblemReports problems;

  /// Passes a report on.
  final ShareText onShare;

  static String _nameOf(ProblemKind kind, AppLocalizations texts) => switch (kind) {
    ProblemKind.crash => texts.problemCrash,
    ProblemKind.notResponding => texts.problemNotResponding,
    ProblemKind.error => texts.problemError,
  };

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(texts.problemReports)),
      body: ListenableBuilder(
        listenable: problems,
        builder: (context, _) {
          final reports = problems.reports;
          if (reports.isEmpty) return MessageView(icon: Icons.check, text: texts.noProblemReports);
          return ListView(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            children: [
              Padding(padding: const EdgeInsets.all(16), child: Text(texts.problemReportsText)),
              for (final report in reports)
                ListTile(
                  title: Text(formatDayAndTime(report.time)),
                  subtitle: Text(_nameOf(report.kind, texts)),
                  onTap: () => unawaited(
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (context) => ProblemReportScreen(problems: problems, report: report, onShare: onShare),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The text of one report, exactly as it would be shared (STA-7, STA-8).
class ProblemReportScreen extends StatelessWidget {
  /// Creates the screen for [report].
  const ProblemReportScreen({required this.problems, required this.report, required this.onShare, super.key});

  static final _log = Logger('ProblemReportScreen');

  /// Holds the reports.
  final ProblemReports problems;

  /// The one that is shown.
  final ProblemReport report;

  /// Passes it on.
  final ShareText onShare;

  Future<void> _share(BuildContext context, String text) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    try {
      await onShare(text, subject: '${texts.appName}: ${texts.problemReport}');
    } on PlatformException catch (e, s) {
      _log.warning('A report could not be shared: ${e.code}', e, s);
      messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
    }
  }

  Future<void> _delete(BuildContext context) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    final agreed = await askWhether(
      context,
      title: texts.deleteReportQuestion,
      action: texts.delete,
      text: texts.eraseText,
    );
    if (!agreed) return;
    final isDone = await problems.delete(report);
    if (!isDone) {
      messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
    } else if (context.mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final text = report.describe(texts.appName);
    return Scaffold(
      appBar: AppBar(title: Text(texts.problemReport)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  // The text is English, whatever the language of the app is.
                  child: SelectableText(
                    text,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: [
                  TextButton(onPressed: () => unawaited(_delete(context)), child: Text(texts.delete)),
                  FilledButton(onPressed: () => unawaited(_share(context, text)), child: Text(texts.share)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
