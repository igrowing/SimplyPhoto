/// New photos up to this number are recognized without a word, at any battery level (`AUT-9`).
const int silentPhotos = 50;

/// Below this level of the battery in percent, many photos wait for the charger (`AUT-11`).
const int lowBattery = 20;

/// Attempts for a photo that cannot be read (`AUT-15`).
const int labelAttempts = 3;

/// Failures of the recognition in a row after which it stops for good (`AUT-15`).
const int mostRecognitionFailures = 5;

/// How the device is now.
class DeviceState {
  /// Creates the state.
  const DeviceState({
    required this.battery,
    required this.isCharging,
    required this.isWarm,
    required this.isBackgroundRestricted,
  });

  /// Level in percent.
  final int battery;

  /// Whether it is connected to a charger.
  final bool isCharging;

  /// Whether it is so warm that work should wait (`AUT-12`).
  final bool isWarm;

  /// Whether the user or the system forbade the app to work in the background (`AUT-18`).
  final bool isBackgroundRestricted;
}

/// What the recognition is doing (`SET-2`).
enum TaggingState {
  /// The user switched it off.
  off,

  /// Every photo was looked at.
  complete,

  /// It is at work.
  scanning,

  /// It goes on by itself in a moment, or the next time the app is used.
  soon,

  /// It waits for the charger.
  charger,

  /// It waits until the device is cooler.
  cooling,

  /// The settings of the battery do not let it work in the background.
  restricted,

  /// It does not work on this phone.
  broken,
}

/// Why the recognition of [waiting] photos has to wait, `null` if it may go on (`AUT-9` to `AUT-12`).
///
/// [isCancelled] says that the user stopped it since the last start of the app.
TaggingState? reasonToWait(
  DeviceState device, {
  required int waiting,
  required bool onlyCharging,
  required bool isCancelled,
}) {
  if (device.isWarm) return TaggingState.cooling;
  if (device.isCharging) return null;
  final needsCharger = onlyCharging || isCancelled || waiting > silentPhotos && device.battery < lowBattery;
  return needsCharger ? TaggingState.charger : null;
}
