import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/task_queue.dart';

/// Shows how far a long task is, with a button to cancel it, while [child] stays usable (OPS-11, OPS-13).
///
/// The notification says the same, but the user may not have allowed it.
class TaskBar extends StatefulWidget {
  /// Follows [tasks].
  const TaskBar({required this.tasks, required this.child, super.key});

  /// The long tasks.
  final TaskQueue tasks;

  /// The screen.
  final Widget child;

  @override
  State<TaskBar> createState() => _TaskBarState();
}

class _TaskBarState extends State<TaskBar> {
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _bar;

  @override
  void initState() {
    super.initState();
    widget.tasks.addListener(_follow);
  }

  bool _isPinned = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isPinned = PinnedScope.of(context);
    if (isPinned == _isPinned) return;
    _isPinned = isPinned;
    if (_bar == null) return;
    // It is shown again with or without its button.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bar?.close();
      _bar = null;
      _follow();
    });
  }

  @override
  void dispose() {
    widget.tasks.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    final isRunning = widget.tasks.current != null;
    if (!isRunning) {
      _bar?.close();
      _bar = null;
      return;
    }
    if (_bar != null) return;
    final texts = AppLocalizations.of(context);
    // Behind another message it would come late, and could not be closed when the task is done.
    final messenger = ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..removeCurrentSnackBar();
    final bar = messenger.showSnackBar(
      SnackBar(
        duration: const Duration(days: 1),
        content: ListenableBuilder(
          listenable: widget.tasks,
          builder: (context, _) => Text(switch (widget.tasks.current) {
            final task? => '${task.text.title}: ${task.progressOf(task.done)}',
            null => texts.changingPhotos,
          }),
        ),
        action: _isPinned ? null : SnackBarAction(label: texts.cancel, onPressed: widget.tasks.cancel),
      ),
    );
    _bar = bar;
    unawaited(
      bar.closed.then((_) {
        if (_bar == bar && widget.tasks.current == null) _bar = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
