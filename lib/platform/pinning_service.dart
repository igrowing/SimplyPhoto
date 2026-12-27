import 'package:flutter/services.dart';

/// Tells whether the app is pinned to the screen, so that the phone can be lent (23).
abstract interface class PinningService {
  /// The state now, and then each change.
  Stream<bool> get states;

  /// Whether the phone is used with gestures instead of the buttons Back, Home and Overview. Unpinning differs then.
  Future<bool> hasGestures();
}

/// [PinningService] of Android: its app pinning.
class AndroidPinningService implements PinningService {
  /// Creates the adapter.
  const AndroidPinningService();

  static const _channel = MethodChannel('simplyphoto/pinning');
  static const _states = EventChannel('simplyphoto/pinning.states');

  @override
  Stream<bool> get states => _states.receiveBroadcastStream().map((state) => state == true);

  @override
  Future<bool> hasGestures() async =>
      await _channel.invokeMethod<bool>('hasGestures') ?? (throw PlatformException(code: 'empty'));
}
