import 'package:flutter/services.dart';

/// Lets the system start the app's work while the app is closed (AUT-13).
abstract interface class BackgroundWork {
  /// Begins to take orders. [onCheck] looks for new photos and returns whether some are left to be recognized. [onStop]
  /// ends that soon.
  Future<void> listen({required Future<bool> Function() onCheck, required void Function() onStop});

  /// Asks for another check as soon as the device is charging (AUT-10, AUT-11).
  Future<void> continueWhileCharging();
}

/// [BackgroundWork] of Android, with its job scheduler.
class AndroidBackgroundWork implements BackgroundWork {
  /// Creates it.
  const AndroidBackgroundWork();

  static const _channel = MethodChannel('simplyphoto/background');

  @override
  Future<void> listen({required Future<bool> Function() onCheck, required void Function() onStop}) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'check':
          return onCheck();
        case 'stop':
          onStop();
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    return _channel.invokeMethod('ready');
  }

  @override
  Future<void> continueWhileCharging() => _channel.invokeMethod('continueWhileCharging');
}
