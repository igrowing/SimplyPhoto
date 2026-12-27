import 'package:flutter/services.dart';

/// What the notification of a long task says.
class TaskNoticeText {
  /// Creates the text.
  const TaskNoticeText({required this.channel, required this.title, required this.cancel});

  /// Name of this kind of notifications in the settings of the system.
  final String channel;

  /// Kind of the task.
  final String title;

  /// Label of the button that cancels it.
  final String cancel;
}

/// Shows a long task to the user while it runs, and keeps the app alive as long (OPS-11, OPS-12).
abstract interface class TaskNotice {
  /// Fires when the user cancels in the notification.
  Stream<void> get cancelled;

  /// Asks for the permission to show notifications, if the system has such a question.
  Future<void> askPermission();

  /// Shows or updates the notification. [progress] is a text such as "3 of 20".
  Future<void> show(TaskNoticeText text, {required String progress, required int done, required int total});

  /// Removes it.
  Future<void> hide();
}

/// For a screen that begins no long tasks.
class NoTaskNotice implements TaskNotice {
  /// Creates it.
  const NoTaskNotice();

  @override
  Stream<void> get cancelled => const Stream.empty();

  @override
  Future<void> askPermission() async {}

  @override
  Future<void> show(TaskNoticeText text, {required String progress, required int done, required int total}) async {}

  @override
  Future<void> hide() async {}
}

/// [TaskNotice] of Android: a service in the foreground.
class AndroidTaskNotice implements TaskNotice {
  static const _channel = MethodChannel('simplyphoto/tasks');
  static const _events = EventChannel('simplyphoto/task_cancelled');

  @override
  late final Stream<void> cancelled = _events.receiveBroadcastStream();

  @override
  Future<void> askPermission() => _channel.invokeMethod('askPermission');

  @override
  Future<void> show(TaskNoticeText text, {required String progress, required int done, required int total}) =>
      _channel.invokeMethod('show', {
        'channel': text.channel,
        'title': text.title,
        'cancel': text.cancel,
        'progress': progress,
        'done': done,
        'total': total,
      });

  @override
  Future<void> hide() => _channel.invokeMethod('hide');
}
