import 'package:flutter/services.dart';

/// What is known about where the phone is (MAP-19).
sealed class LocationState {
  const LocationState();
}

/// The phone is looking for its position.
final class LocationSearching extends LocationState {
  /// Creates it.
  const LocationSearching();
}

/// The user does not allow it.
final class LocationRefused extends LocationState {
  /// Creates it.
  const LocationRefused();
}

/// Location is switched off in the phone.
final class LocationOff extends LocationState {
  /// Creates it.
  const LocationOff();
}

/// The phone knows where it is.
final class LocationFound extends LocationState {
  /// Creates it.
  const LocationFound(this.latitude, this.longitude);

  /// Degrees.
  final double latitude;

  /// Degrees.
  final double longitude;
}

/// Finds out where the phone is. The position is not kept (MAP-18).
abstract interface class LocationService {
  /// Follows the position as long as somebody listens, and asks for the permission if it is missing.
  Stream<LocationState> follow();
}

/// [LocationService] of Android.
class AndroidLocationService implements LocationService {
  /// Creates the adapter.
  const AndroidLocationService();

  static const _channel = EventChannel('simplyphoto/location');

  @override
  Stream<LocationState> follow() => _channel.receiveBroadcastStream().map(
    (event) => switch (event) {
      'searching' => const LocationSearching(),
      'refused' => const LocationRefused(),
      'off' => const LocationOff(),
      [final double latitude, final double longitude] => LocationFound(latitude, longitude),
      _ => throw const FormatException('Unexpected state of the location'),
    },
  );
}
