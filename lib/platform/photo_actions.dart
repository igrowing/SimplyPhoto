import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

/// Hands photos to other apps and to the system. Throws a [PlatformException] if that fails.
abstract interface class PhotoActions {
  /// Opens the system's share list with one or several [photos] (SEL-7).
  Future<void> share(List<PhotoAddress> photos);

  /// Lets the user choose an editor. Returns `false` if there is none (VIE-14).
  Future<bool> edit(PhotoAddress photo);

  /// Whether the phone offers screen savers (VIE-28).
  Future<bool> hasScreenSaver();

  /// Makes the photo the one the screen saver shows, and opens the system page to switch it on.
  Future<void> setScreenSaver(PhotoAddress photo);

  /// Address of the photo the screen saver shows, or `null`.
  Future<String?> screenSaverPhoto();

  /// Lets the screen saver show no photo (VIE-29).
  Future<void> clearScreenSaver();

  /// Makes [part] of the photo the wallpaper, [width] pixels wide (VIE-26).
  Future<void> setWallpaper(
    PhotoAddress photo,
    PhotoPart part, {
    required int width,
    required bool home,
    required bool lock,
  });

  /// Keeps the screen on, or lets the system switch it off again.
  Future<void> keepScreenOn({required bool on});

  /// Shows a position in another map app. Returns `false` if there is none (MAP-11).
  Future<bool> openInMapApp(double latitude, double longitude);

  /// Opens a page in the browser. Returns `false` if there is none.
  Future<bool> openPage(Uri page);
}

/// [PhotoActions] of Android.
class AndroidPhotoActions implements PhotoActions {
  /// Creates the adapter.
  const AndroidPhotoActions();

  static const _channel = MethodChannel('simplyphoto/actions');

  static Map<String, Object> _photo(PhotoAddress photo) => {'uri': photo.uri, 'mimeType': photo.mimeType};

  @override
  Future<void> share(List<PhotoAddress> photos) => _channel.invokeMethod('share', {
    'uris': [for (final photo in photos) photo.uri],
    'mimeType': commonMimeType([for (final photo in photos) photo.mimeType]),
  });

  @override
  Future<bool> edit(PhotoAddress photo) async =>
      await _channel.invokeMethod<bool>('edit', _photo(photo)) ?? (throw PlatformException(code: 'empty'));

  @override
  Future<bool> hasScreenSaver() async =>
      await _channel.invokeMethod<bool>('hasScreenSaver') ?? (throw PlatformException(code: 'empty'));

  @override
  Future<void> setScreenSaver(PhotoAddress photo) => _channel.invokeMethod('setScreenSaver', _photo(photo));

  @override
  Future<String?> screenSaverPhoto() => _channel.invokeMethod<String>('screenSaverPhoto');

  @override
  Future<void> clearScreenSaver() => _channel.invokeMethod('clearScreenSaver');

  @override
  Future<void> setWallpaper(
    PhotoAddress photo,
    PhotoPart part, {
    required int width,
    required bool home,
    required bool lock,
  }) => _channel.invokeMethod('setWallpaper', {
    ..._photo(photo),
    'part': [part.left, part.top, part.right, part.bottom],
    'width': width,
    'home': home,
    'lock': lock,
  });

  @override
  Future<void> keepScreenOn({required bool on}) => _channel.invokeMethod('keepScreenOn', on);

  @override
  Future<bool> openInMapApp(double latitude, double longitude) {
    final position = '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';
    return _view('geo:$position?q=$position');
  }

  @override
  Future<bool> openPage(Uri page) => _view('$page');

  static Future<bool> _view(String address) async =>
      await _channel.invokeMethod<bool>('view', address) ?? (throw PlatformException(code: 'empty'));
}
