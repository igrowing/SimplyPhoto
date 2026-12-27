import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

/// The system cannot hand over so many photos at once (BAK-19).
class TooManyToShare implements Exception {
  /// At most [possible] photos can be shared.
  const TooManyToShare(this.possible);

  /// How many are possible.
  final int possible;

  @override
  String toString() => 'TooManyToShare: at most $possible';
}

/// Hands photos to other apps and to the system. Throws a [PlatformException] if that fails.
abstract interface class PhotoActions {
  /// Opens the system's share list with one or several [photos] (SEL-7). Throws [TooManyToShare].
  Future<void> share(List<PhotoAddress> photos);

  /// Opens the system's share list with a [text], such as the report of a crash (STA-7).
  Future<void> shareText(String text, {required String subject});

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

  /// Shows or hides the status and navigation bars (VIE-11).
  Future<void> showSystemBars({required bool shown});

  /// Shows a position in another map app. Returns `false` if there is none (MAP-11).
  Future<bool> openInMapApp(double latitude, double longitude);

  /// Whether an app can show the files of a folder (13.2).
  Future<bool> hasFileManager();

  /// Shows [folder] in a file manager. Returns `false` if there is none, or if it does not know the folder.
  Future<bool> openFolder(PhotoFolder folder);

  /// Opens a page in the browser. Returns `false` if there is none.
  Future<bool> openPage(Uri page);
}

/// How the bars are shown or hidden on the Android with the API level [version].
///
/// Flutter ignores [SystemUiMode.edgeToEdge] before Android 10 (29), so hidden bars would never come back. Asking for
/// both bars brings back what the app starts with there.
SystemUiMode systemBarsMode(int version, {required bool shown}) => switch (shown) {
  false => SystemUiMode.immersiveSticky,
  true => version < 29 ? SystemUiMode.manual : SystemUiMode.edgeToEdge,
};

/// [PhotoActions] of Android.
class AndroidPhotoActions implements PhotoActions {
  /// Creates the adapter.
  const AndroidPhotoActions();

  static const _channel = MethodChannel('simplyphoto/actions');

  static Map<String, Object> _photo(PhotoAddress photo) => {'uri': photo.uri, 'mimeType': photo.mimeType};

  @override
  Future<void> share(List<PhotoAddress> photos) async {
    try {
      await _channel.invokeMethod<void>('share', {
        'uris': [for (final photo in photos) photo.uri],
        'mimeType': commonMimeType([for (final photo in photos) photo.mimeType]),
      });
    } on PlatformException catch (e) {
      if (e.details case final int possible) throw TooManyToShare(possible);
      rethrow;
    }
  }

  @override
  Future<void> shareText(String text, {required String subject}) =>
      _channel.invokeMethod('shareText', {'text': text, 'subject': subject});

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
  Future<void> showSystemBars({required bool shown}) async {
    final version = await _channel.invokeMethod<int>('androidVersion') ?? (throw PlatformException(code: 'empty'));
    final mode = systemBarsMode(version, shown: shown);
    await SystemChrome.setEnabledSystemUIMode(
      mode,
      overlays: mode == SystemUiMode.manual ? SystemUiOverlay.values : null,
    );
  }

  @override
  Future<bool> openInMapApp(double latitude, double longitude) {
    final position = '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';
    return _view('geo:$position?q=$position');
  }

  @override
  Future<bool> hasFileManager() async =>
      await _channel.invokeMethod<bool>('hasFileManager') ?? (throw PlatformException(code: 'empty'));

  @override
  Future<bool> openFolder(PhotoFolder folder) async =>
      await _channel.invokeMethod<bool>('openFolder', {'volume': folder.volume, 'path': folder.path}) ??
      (throw PlatformException(code: 'empty'));

  @override
  Future<bool> openPage(Uri page) => _view('$page');

  static Future<bool> _view(String address) async =>
      await _channel.invokeMethod<bool>('view', address) ?? (throw PlatformException(code: 'empty'));
}
