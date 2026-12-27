import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/task_notice.dart';

/// The work of a task. It reports how many photos are done, and stops before the next one when told so.
typedef TaskWork = Future<ChangeReport> Function({
  required void Function(int done) onProgress,
  required bool Function() isCancelled,
});

/// A long task that runs now.
class RunningTask {
  RunningTask._(this.text, this.progressOf, this.total);

  /// What the notification says.
  final TaskNoticeText text;

  /// Tells how far the task is, such as "3 of 20".
  final String Function(int done) progressOf;

  /// Number of photos.
  final int total;

  /// Number of photos done.
  int get done => _done;
  int _done = 0;

  bool _isCancelled = false;
}

/// Runs long tasks one after another and shows how far they are (19.4).
class TaskQueue extends ChangeNotifier {
  /// Creates the queue.
  TaskQueue(this._notice) {
    _cancelled = _notice.cancelled.listen(
      (_) => cancel(),
      onError: (Object e, StackTrace s) => _log.warning('The notification cannot report its button', e, s),
    );
  }

  static final _log = Logger('TaskQueue');

  /// Short tasks are over before a notification could be read.
  static const _patience = Duration(seconds: 1);
  static const _updateInterval = Duration(milliseconds: 500);

  final TaskNotice _notice;
  late final StreamSubscription<void> _cancelled;
  Future<void> _last = Future.value();
  Timer? _timer;
  int _shownDone = -1;

  /// The task the user can follow now, `null` if there is none or it has only begun.
  RunningTask? get current => _isShown ? _current : null;
  RunningTask? _current;

  /// Whether a task runs, also one that has only begun.
  bool get isRunning => _current != null;
  bool _isShown = false;

  /// Runs [work] on [total] photos as soon as the tasks before it are done.
  Future<ChangeReport> run({
    required TaskNoticeText text,
    required String Function(int done) progressOf,
    required int total,
    required TaskWork work,
  }) {
    final before = _last;
    final result = _run(before, RunningTask._(text, progressOf, total), work);
    // Whoever started a task hears of its failure. The next one starts anyway.
    _last = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<ChangeReport> _run(Future<void> before, RunningTask task, TaskWork work) async {
    await before;
    _current = task;
    _shownDone = -1;
    _timer = Timer(_patience, () {
      _isShown = true;
      notifyListeners();
      _showNotice();
      _timer = Timer.periodic(_updateInterval, (_) => _showNotice());
    });
    try {
      return await work(
        onProgress: (done) {
          task._done = done;
          if (_isShown) notifyListeners();
        },
        isCancelled: () => task._isCancelled,
      );
    } finally {
      _timer?.cancel();
      _current = null;
      if (_isShown) {
        _isShown = false;
        notifyListeners();
        await _tell(_notice.hide);
      }
    }
  }

  void _showNotice() {
    final task = _current;
    if (task == null || task.done == _shownDone) return;
    _shownDone = task.done;
    unawaited(
      _tell(() => _notice.show(task.text, progress: task.progressOf(task.done), done: task.done, total: task.total)),
    );
  }

  /// The task goes on without its notification.
  Future<void> _tell(Future<void> Function() tell) async {
    try {
      await tell();
    } on PlatformException catch (e, s) {
      _log.warning('The notification of a task failed: ${e.code}', e, s);
    }
  }

  /// Stops the running task before its next photo (OPS-13).
  void cancel() => _current?._isCancelled = true;

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_cancelled.cancel());
    super.dispose();
  }
}
