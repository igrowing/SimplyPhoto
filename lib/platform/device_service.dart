import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

/// Reports battery and temperature, and whether the app may work in the background.
abstract interface class DeviceService {
  /// The state now.
  Future<DeviceState> state();

  /// Opens the page of the system on which background work is allowed (AUT-18).
  Future<void> openBatterySettings();
}

/// [DeviceService] of Android.
class AndroidDeviceService implements DeviceService {
  /// Creates the service.
  const AndroidDeviceService();

  static const _channel = MethodChannel('simplyphoto/device');

  @override
  Future<DeviceState> state() async {
    final answer = await _channel.invokeMapMethod<String, Object>('state');
    if (answer case {
      'battery': final int battery,
      'charging': final bool isCharging,
      'warm': final bool isWarm,
      'restricted': final bool isRestricted,
    }) {
      return DeviceState(
        battery: battery,
        isCharging: isCharging,
        isWarm: isWarm,
        isBackgroundRestricted: isRestricted,
      );
    }
    throw const FormatException('Unexpected state of the device');
  }

  @override
  Future<void> openBatterySettings() => _channel.invokeMethod('openBatterySettings');
}
