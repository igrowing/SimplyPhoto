import 'package:flutter/services.dart';

/// Looks up addresses with the service of the phone (AUT-20).
///
/// The position goes to that service, so it is not asked if the user switched that off (AUT-22).
abstract interface class AddressService {
  /// Street and number at a position, in the language with the tag [language]. `null` if there is none. Throws a
  /// [PlatformException] if the service fails, for example without internet.
  Future<String?> streetAt(double latitude, double longitude, {required String language});
}

/// [AddressService] of Android: its `Geocoder`.
class AndroidAddressService implements AddressService {
  /// Creates the adapter.
  const AndroidAddressService();

  static const _channel = MethodChannel('simplyphoto/places');

  @override
  Future<String?> streetAt(double latitude, double longitude, {required String language}) =>
      _channel.invokeMethod<String>('street', {'latitude': latitude, 'longitude': longitude, 'language': language});
}
