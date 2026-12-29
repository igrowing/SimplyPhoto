import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// Light, dark or as the system.
enum AppTheme {
  /// As the system.
  system,

  /// Light.
  light,

  /// Dark.
  dark,
}

/// The values of the settings screen (22). A change takes effect at once and is remembered.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._store);

  /// Reads the remembered values from [store]. A damaged one is logged, and its default is used.
  static Future<AppSettings> load(SettingsStore store) async {
    final settings = AppSettings._(store);
    Future<void> read(String key, void Function(String text) use) async {
      final text = await store.read(key);
      if (text == null) return;
      try {
        use(text);
      } on FormatException catch (e, s) {
        _log.warning('The setting $key is damaged and is not used', e, s);
      }
    }

    await [
      read(_themeKey, (text) => settings._theme = AppTheme.values.asNameMap()[text] ?? (throw FormatException(text))),
      read(_languageKey, (text) => settings._language = text.isEmpty ? null : text),
      read(_slideshowKey, (text) => settings._slideshowInterval = _checkedInterval(int.parse(text))),
      read(
        _panAndZoomKey,
        (text) => settings._pansAndZooms = bool.tryParse(text) ?? (throw FormatException('Not yes or no', text)),
      ),
      read(_toolbarKey, (text) => settings._toolbarDelay = text == _never ? null : _checkedDelay(int.parse(text))),
      read(_gapKey, (text) => settings._photoGap = _checkedGap(int.parse(text))),
      read(_libraryKey, (text) => settings._library = LibraryOptions.decode(text)),
      read(_albumsKey, (text) => settings._albums = AlbumChoices.decode(text)),
      read(
        _addressesKey,
        (text) => settings._looksUpAddresses = bool.tryParse(text) ?? (throw FormatException('Not yes or no', text)),
      ),
      read(
        _recognizeKey,
        (text) => settings._recognizesPhotos = bool.tryParse(text) ?? (throw FormatException('Not yes or no', text)),
      ),
      read(
        _facesKey,
        (text) => settings._groupsFaces = bool.tryParse(text) ?? (throw FormatException('Not yes or no', text)),
      ),
      read(
        _onlyChargingKey,
        (text) =>
            settings._recognizesOnlyCharging = bool.tryParse(text) ?? (throw FormatException('Not yes or no', text)),
      ),
    ].wait;
    return settings;
  }

  static final _log = Logger('AppSettings');
  static const _themeKey = 'settings.theme';
  static const _languageKey = 'settings.language';
  static const _slideshowKey = 'settings.slideshowInterval';
  static const _panAndZoomKey = 'settings.panAndZoom';
  static const _toolbarKey = 'settings.toolbarDelay';
  static const _gapKey = 'settings.photoGap';
  static const _libraryKey = 'settings.library';
  static const _albumsKey = 'settings.albums';
  static const _addressesKey = 'settings.lookUpAddresses';
  static const _recognizeKey = 'settings.recognizePhotos';
  static const _facesKey = 'settings.groupFaces';
  static const _onlyChargingKey = 'settings.recognizeOnlyCharging';
  static const _never = 'never';

  /// Shortest and longest [slideshowInterval].
  static const slideshowRange = (Duration(milliseconds: 500), Duration(seconds: 30));

  /// Shortest and longest [toolbarDelay].
  static const toolbarRange = (Duration(seconds: 1), Duration(seconds: 30));

  /// Largest [photoGap].
  static const largestGap = 30;

  final SettingsStore _store;

  static Duration _checked(int milliseconds, (Duration, Duration) range) {
    final value = Duration(milliseconds: milliseconds);
    return value < range.$1 || value > range.$2 ? throw FormatException('Out of range', milliseconds) : value;
  }

  static Duration _checkedInterval(int milliseconds) => _checked(milliseconds, slideshowRange);

  static Duration _checkedDelay(int milliseconds) => _checked(milliseconds, toolbarRange);

  static int _checkedGap(int pixels) =>
      pixels < 0 || pixels > largestGap ? throw FormatException('Out of range', pixels) : pixels;

  Future<void> _write(String key, String value) {
    notifyListeners();
    return _store.write(key, value);
  }

  /// Light, dark or as the system.
  AppTheme get theme => _theme;
  AppTheme _theme = AppTheme.system;

  /// Changes [theme].
  Future<void> setTheme(AppTheme value) {
    _theme = value;
    return _write(_themeKey, value.name);
  }

  /// Language tag such as `en`, `null` for the system's language.
  String? get language => _language;
  String? _language;

  /// Changes [language].
  Future<void> setLanguage(String? tag) {
    _language = tag;
    return _write(_languageKey, tag ?? '');
  }

  /// How long a slideshow shows each photo (VIE-18).
  Duration get slideshowInterval => _slideshowInterval;
  Duration _slideshowInterval = const Duration(milliseconds: 1500);

  /// Changes [slideshowInterval]. Throws a [FormatException] outside [slideshowRange] (SET-4).
  Future<void> setSlideshowInterval(Duration value) {
    _slideshowInterval = _checkedInterval(value.inMilliseconds);
    return _write(_slideshowKey, '${value.inMilliseconds}');
  }

  /// Whether the photos of a slideshow move slowly (VIE-36).
  bool get pansAndZooms => _pansAndZooms;
  bool _pansAndZooms = false;

  /// Changes [pansAndZooms].
  Future<void> setPansAndZooms({required bool value}) {
    _pansAndZooms = value;
    return _write(_panAndZoomKey, '$value');
  }

  /// After which time the viewer's toolbar hides, `null` for never (VIE-11).
  Duration? get toolbarDelay => _toolbarDelay;
  Duration? _toolbarDelay = const Duration(seconds: 3);

  /// Changes [toolbarDelay]. Throws a [FormatException] outside [toolbarRange] (SET-4).
  Future<void> setToolbarDelay(Duration? value) {
    _toolbarDelay = value == null ? null : _checkedDelay(value.inMilliseconds);
    return _write(_toolbarKey, value == null ? _never : '${value.inMilliseconds}');
  }

  /// Space between photos in physical pixels (GAL-1).
  int get photoGap => _photoGap;
  int _photoGap = 5;

  /// Changes [photoGap]. Throws a [FormatException] for less than 0 or more than [largestGap] (SET-4).
  Future<void> setPhotoGap(int pixels) {
    _photoGap = _checkedGap(pixels);
    return _write(_gapKey, '$pixels');
  }

  /// Which photos are shown (VID-7, CAM-4).
  LibraryOptions get library => _library;
  LibraryOptions _library = const LibraryOptions();

  /// Changes [library].
  Future<void> setLibrary(LibraryOptions value) {
    _library = value;
    return _write(_libraryKey, value.encode());
  }

  /// Whether street and number are looked up (AUT-22).
  bool get looksUpAddresses => _looksUpAddresses;
  bool _looksUpAddresses = true;

  /// Changes [looksUpAddresses].
  Future<void> setLooksUpAddresses({required bool value}) {
    _looksUpAddresses = value;
    return _write(_addressesKey, '$value');
  }

  /// Whether the app looks for what is in the photos (AUT-8).
  bool get recognizesPhotos => _recognizesPhotos;
  bool _recognizesPhotos = true;

  /// Changes [recognizesPhotos].
  Future<void> setRecognizesPhotos({required bool value}) {
    _recognizesPhotos = value;
    return _write(_recognizeKey, '$value');
  }

  /// Whether the app groups people by their faces (PEO-1).
  bool get groupsFaces => _groupsFaces;
  bool _groupsFaces = true;

  /// Changes [groupsFaces].
  Future<void> setGroupsFaces({required bool value}) {
    _groupsFaces = value;
    return _write(_facesKey, '$value');
  }

  /// Whether both always wait for the charger (AUT-11).
  bool get recognizesOnlyCharging => _recognizesOnlyCharging;
  bool _recognizesOnlyCharging = false;

  /// Changes [recognizesOnlyCharging].
  Future<void> setRecognizesOnlyCharging({required bool value}) {
    _recognizesOnlyCharging = value;
    return _write(_onlyChargingKey, '$value');
  }

  /// What the user decided about the Albums tab (3.4).
  AlbumChoices get albums => _albums;
  AlbumChoices _albums = const AlbumChoices();

  /// Changes [albums].
  Future<void> setAlbums(AlbumChoices value) {
    _albums = value;
    return _write(_albumsKey, value.encode());
  }
}
