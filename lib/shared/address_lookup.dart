import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/address_service.dart';
import 'package:simplyphoto/shared/app_settings.dart';

/// Looks up street and number of the photo whose details are open (18.4).
class AddressLookup {
  /// Creates the service.
  AddressLookup({required this._photos, required this._service, required this._settings, required this._places});

  static final _log = Logger('AddressLookup');

  final PhotoRepository _photos;
  final AddressService _service;
  final AppSettings _settings;

  /// Knows the language of the places.
  final PlaceFinder _places;

  bool _isAsking = false;
  bool _wasAsked = false;
  bool _isRunning = false;
  Future<void> Function()? _next;

  /// Looks up the address of [photo], which has none yet, and stores it. The library then tells that it changed.
  ///
  /// Nothing is sent before the user agreed. If the user was not asked yet, [ask] does that (AUT-22). A failure is
  /// only logged, and the next call tries it again (AUT-25).
  Future<void> lookUp(PhotoId photo, double latitude, double longitude, {required Future<bool?> Function() ask}) async {
    if (_settings.looksUpAddresses == null) {
      // A question that was put aside comes back after the next start.
      if (_isAsking || _wasAsked) return;
      _isAsking = true;
      final answer = await ask();
      _isAsking = false;
      _wasAsked = true;
      if (answer == null) return;
      await _settings.setLooksUpAddresses(value: answer);
    }
    if (!(_settings.looksUpAddresses ?? false)) return;
    // One at a time, and only the photo the user is looking at now (AUT-23).
    _next = () => _store(photo, latitude, longitude);
    if (_isRunning) return;
    _isRunning = true;
    for (var work = _next; work != null; work = _next) {
      _next = null;
      await work();
    }
    _isRunning = false;
  }

  Future<void> _store(PhotoId photo, double latitude, double longitude) async {
    try {
      final street = await _service.streetAt(latitude, longitude, language: _places.language);
      if (street != null && street.trim().isNotEmpty) await _photos.saveAddress(photo, street.trim());
    } on Exception catch (e, s) {
      _log.info('No address was found', e, s);
    }
  }
}
