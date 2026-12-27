import 'dart:async';

import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/shared/task_queue.dart';

/// Runs changes of photos as long tasks: checks before, says at the end how it went (19.4).
class PhotoTasks {
  /// Creates it.
  PhotoTasks({required this.services, required this.askForFiles, required this.screen});

  static final _log = Logger('PhotoTasks');
  static const _askedKey = 'notifications.asked';

  /// From this number of files on, the user is asked for the permission to show notifications (30).
  static const _manyFiles = 20;

  /// How long the user can take a deletion back (OPS-8).
  static const _undoTime = Duration(seconds: 6);

  /// The services of the app.
  final AppServices services;

  /// Returns whether files may be changed.
  final Future<bool> Function() askForFiles;

  /// The main screen. A dialog opens from there when the screen that started a task is gone.
  final BuildContext Function() screen;

  int _messages = 0;

  /// Whether a message about a finished task is shown.
  bool get isTelling => _messages > 0;

  /// Begins [work] on [ids], which then goes on by itself. Returns whether it was begun.
  ///
  /// The arguments are those of [run]. [after] is called when it is done, before the message.
  Future<bool> begin(
    BuildContext context,
    List<PhotoId> ids, {
    required String title,
    required TaskWork work,
    required String? Function(ChangeReport report) message,
    bool everyFormat = true,
    Future<void> Function(ChangeReport report)? after,
    AsyncCallback? undo,
  }) {
    final begun = Completer<bool>();
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    unawaited(
      run(
        context,
        ids,
        title: title,
        work: work,
        message: message,
        everyFormat: everyFormat,
        after: after,
        undo: undo,
        onBegun: begun.complete,
      ).onError((Object e, StackTrace s) {
        _log.severe('Photos could not be changed', e, s);
        if (!begun.isCompleted) begun.complete(false);
        messenger.showSnackBar(SnackBar(content: Text(texts.changeFailed)));
        return null;
      }),
    );
    return begun.future;
  }

  /// Checks [ids], runs [work] and reports. Calls [onBegun] as soon as it is clear whether anything is changed.
  ///
  /// [title] is shown in the notification. [message] is what is said at the end, `null` for nothing. [everyFormat]
  /// tells that the files themselves are touched, also those that hold no metadata. With [undo] the message has a
  /// button for it.
  Future<ChangeReport?> run(
    BuildContext context,
    List<PhotoId> ids, {
    required String title,
    required TaskWork work,
    required String? Function(ChangeReport report) message,
    required ValueChanged<bool> onBegun,
    required bool everyFormat,
    Future<void> Function(ChangeReport report)? after,
    AsyncCallback? undo,
  }) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    if (!await askForFiles()) {
      messenger.showSnackBar(SnackBar(content: Text(texts.needsFiles)));
      onBegun(false);
      return null;
    }
    // One photo is tried at once. Its failure is told in the same way.
    final blocked = ids.length == 1
        ? const <PhotoFailure>[]
        : await services.photos.checkWritable(ids, everyFormat: everyFormat);
    if (blocked.isNotEmpty) {
      if (context.mounted) {
        unawaited(showFailures(context, blocked, title: texts.notWritableTitle, text: texts.notWritableText));
      }
      onBegun(false);
      return null;
    }
    await _askForNotifications(ids.length);
    onBegun(true);
    final report = await _queue(texts, title, ids.length, work);
    await after?.call(report);
    _report(messenger, texts, report, message(report), undo: report.done > 0 ? undo : null);
    return report;
  }

  /// Runs [work] without a question or check before, such as taking back what was just done.
  Future<void> repeat(
    ScaffoldMessengerState messenger,
    AppLocalizations texts,
    List<PhotoId> ids, {
    required String title,
    required TaskWork work,
    required String? Function(ChangeReport report) message,
  }) async {
    final report = await _queue(texts, title, ids.length, work);
    _report(messenger, texts, report, message(report));
  }

  Future<ChangeReport> _queue(AppLocalizations texts, String title, int total, TaskWork work) => services.tasks.run(
    text: TaskNoticeText(channel: texts.taskChannel, title: title, cancel: texts.cancel),
    progressOf: (done) => texts.progressOf(done, total),
    total: total,
    work: work,
  );

  Future<void> _askForNotifications(int files) async {
    if (files < _manyFiles || await services.settings.read(_askedKey) != null) return;
    await services.settings.write(_askedKey, 'yes');
    try {
      await services.notice.askPermission();
    } on PlatformException catch (e, s) {
      _log.warning('The permission for notifications could not be asked for: ${e.code}', e, s);
    }
  }

  void _report(
    ScaffoldMessengerState messenger,
    AppLocalizations texts,
    ChangeReport report,
    String? message, {
    AsyncCallback? undo,
  }) {
    if (message == null) return;
    // Whoever holds the phone now has nothing to do with it (PIN-3).
    final isPinned = services.pinned.value;
    final failures = report.failures;
    void show() {
      final context = screen();
      if (context.mounted) unawaited(showFailures(context, failures, title: texts.failuresTitle));
    }

    final hasBoth = failures.isNotEmpty && undo != null && !isPinned;
    messenger.hideCurrentSnackBar();
    final shown = messenger.showSnackBar(
      SnackBar(
        content: hasBoth
            ? Row(
                children: [
                  Expanded(child: Text(message)),
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: show,
                      child: Text(
                        texts.showFailures,
                        style: TextStyle(color: Theme.of(context).colorScheme.inversePrimary),
                      ),
                    ),
                  ),
                ],
              )
            : Text(message),
        // A reason can be long, and its list must not vanish before it is opened.
        duration: failures.isNotEmpty ? const Duration(seconds: 10) : (undo == null ? _shortTime : _undoTime),
        persist: false,
        action: isPinned
            ? null
            : undo != null
            ? SnackBarAction(label: texts.undo, onPressed: () => unawaited(_undo(messenger, texts, undo)))
            : failures.isEmpty
            ? null
            : SnackBarAction(label: texts.showFailures, onPressed: show),
      ),
    );
    _messages++;
    unawaited(shown.closed.whenComplete(() => _messages--));
  }

  static const _shortTime = Duration(seconds: 4);

  Future<void> _undo(ScaffoldMessengerState messenger, AppLocalizations texts, AsyncCallback undo) async {
    try {
      await undo();
    }
    // The outer edge of a command of the user.
    // ignore: avoid_catches_without_on_clauses
    catch (e, s) {
      _log.severe('Deleted photos could not be brought back', e, s);
      messenger.showSnackBar(SnackBar(content: Text(texts.changeFailed)));
    }
  }
}

/// Why a photo could not be changed, for the user.
String failureText(FailureReason reason, AppLocalizations texts) => switch (reason) {
  FailureReason.protected => texts.failureProtected,
  FailureReason.missing => texts.failureMissing,
  FailureReason.damaged => texts.failureDamaged,
  FailureReason.full => texts.failureFull,
  FailureReason.changed => texts.failureChanged,
  FailureReason.other => texts.failureOther,
};

/// Lists photos that could not be changed, with the reasons (OPS-14, OPS-15).
Future<void> showFailures(BuildContext context, List<PhotoFailure> failures, {required String title, String? text}) =>
    showDialog<void>(
      context: context,
      builder: (context) {
        final texts = AppLocalizations.of(context);
        return AlertDialog(
          title: Text(title),
          contentPadding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
          content: SizedBox(
            width: 480,
            child: CustomScrollView(
              shrinkWrap: true,
              slivers: [
                if (text != null)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    sliver: SliverToBoxAdapter(child: Text(text)),
                  ),
                SliverList.builder(
                  itemCount: failures.length,
                  itemBuilder: (context, index) => ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    title: Text(failures[index].name, textDirection: TextDirection.ltr),
                    subtitle: Text(failureText(failures[index].reason, texts)),
                  ),
                ),
              ],
            ),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(texts.ok))],
        );
      },
    );
