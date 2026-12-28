import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/app_settings.dart';

/// State of the viewer: which photo is shown and what lies over it (9).
class ViewerController extends ChangeNotifier {
  /// Creates the state for the photos [list] of [source] in [order], beginning at [index].
  ViewerController({
    required this._photos,
    required this._store,
    required this._settings,
    required this.source,
    required this.order,
    required this._list,
    required this._index,
  }) {
    if (_index < 0 || _index >= _list.length) throw RangeError.index(_index, _list, 'index', null, _list.length);
  }

  static final _log = Logger('ViewerController');
  static const _detailsKey = 'viewer.details';
  static const _twistedKey = 'viewer.twisted';
  static const _yes = 'yes';

  final PhotoRepository _photos;
  final SettingsStore _store;
  final AppSettings _settings;
  StreamSubscription<void>? _subscription;
  Timer? _toolbarTimer;
  Timer? _slideshowTimer;
  bool _disposed = false;
  int _request = 0;

  /// Which photos are shown.
  final PhotoSource source;

  /// Their order, as in the gallery (VIE-2).
  final SortOrder order;

  /// The photos. Empty when the last one is gone; the viewer then closes (VIE-16).
  PhotoList get photos => _list;
  PhotoList _list;

  /// Number of the photo shown.
  int get index => _index;
  int _index;

  /// Whether these are deleted photos.
  bool get isRecycleBin => source.isRecycleBin;

  /// The photo shown, `null` if none is left.
  PhotoEntry? get current => _list.isEmpty ? null : _list[_index];

  /// Whether the photo shown is known to have a position.
  bool get hasPosition => _positioned == current?.id && current != null;
  PhotoId? _positioned;

  Future<void> _findPosition() async {
    final id = current?.id;
    if (id == null || isRecycleBin || id.isForeign) return;
    try {
      final place = await _photos.sortValue(id, SortField.place);
      if (_disposed || current?.id != id) return;
      final positioned = place == null ? null : id;
      if (positioned == _positioned) return;
      _positioned = positioned;
      notifyListeners();
    } on Exception catch (e, s) {
      _log.severe('It is not known whether a photo has a position', e, s);
    }
  }

  /// Whether the toolbar is there.
  bool get isToolbarShown => _isToolbarShown;
  bool _isToolbarShown = true;

  /// Whether the details are open. Stays from photo to photo and until the next start (DET-2).
  bool get isDetailsOpen => _isDetailsOpen;
  bool _isDetailsOpen = false;

  /// Whether a slideshow runs.
  bool get isSlideshow => _isSlideshow;
  bool _isSlideshow = false;

  /// Whether the user knows how to turn a photo (VIE-10). `true` until that is read, so that no hint comes too early.
  bool get hasTwisted => _hasTwisted;
  bool _hasTwisted = true;

  /// Photos the user moved away while they were shown. The viewer stays on them (VIE-16).
  final _kept = <int>{};

  /// The photo [id] stays here even if it leaves the album it was opened from.
  void keep(PhotoId id) => _kept.add(id.value);

  /// Reads what is remembered and follows changes of the library.
  Future<void> start() async {
    _subscription = _photos.changes.listen((_) => unawaited(_read()));
    unawaited(_findPosition());
    _restartToolbarTimer();
    final (details, twisted) = await (_store.read(_detailsKey), _store.read(_twistedKey)).wait;
    if (_disposed) return;
    _isDetailsOpen = details == _yes;
    _hasTwisted = twisted == _yes;
    notifyListeners();
  }

  Future<void> _read() async {
    final request = ++_request;
    PhotoList found;
    try {
      found = await _photos.photos(source, order);
      final shown = current;
      if (shown != null &&
          _kept.contains(shown.id.value) &&
          !found.ids.contains(shown.id.value) &&
          await _photos.isListed(shown.id)) {
        found = found.withEntry(shown, at: _index);
      }
    } on Exception catch (e, s) {
      _log.severe('The photos of the viewer could not be read again', e, s);
      return;
    }
    if (_disposed || request != _request) return;
    final id = current?.id;
    final place = id == null ? -1 : found.ids.indexOf(id.value);
    _list = found;
    // If the photo is gone, the next one has taken its place (VIE-16).
    _index = place >= 0 ? place : _index.clamp(0, found.isEmpty ? 0 : found.length - 1);
    notifyListeners();
    unawaited(_findPosition());
  }

  /// Whether there is a photo [step] places further.
  bool canMove(int step) => _index + step >= 0 && _index + step < _list.length;

  /// Goes [step] photos further, if there are so many.
  void move(int step) {
    if (step == 0 || !canMove(step)) return;
    _show(_index + step);
  }

  void _show(int index) {
    _index = index;
    _waitForNext();
    notifyListeners();
    unawaited(_findPosition());
  }

  /// A tap on the photo (9.2).
  void toggleToolbar() {
    _isToolbarShown = !_isToolbarShown;
    _restartToolbarTimer();
    notifyListeners();
  }

  /// Shows the toolbar, and with it the arrow back (VIE-30), if it is hidden.
  void showToolbar() {
    if (!_isToolbarShown) toggleToolbar();
  }

  /// Hides the toolbar, for a video or a slideshow.
  void hideToolbar() {
    _toolbarTimer?.cancel();
    if (!_isToolbarShown) return;
    _isToolbarShown = false;
    notifyListeners();
  }

  /// Whether the toolbar may hide by itself. Not while a screen reader is used, which needs more time.
  bool get canHideToolbar => _canHideToolbar;
  bool _canHideToolbar = true;
  set canHideToolbar(bool value) {
    if (value == _canHideToolbar) return;
    _canHideToolbar = value;
    _restartToolbarTimer();
  }

  /// The menu was opened: the toolbar stays three times as long (VIE-11).
  void menuOpened() => _restartToolbarTimer(times: 3);

  /// Commands that are running and may ask the user something.
  int _commands = 0;

  /// Keeps the toolbar as it is during [command], which may ask the user something, and for the usual time after it.
  Future<T> keepToolbarDuring<T>(Future<T> Function() command) async {
    _commands++;
    _toolbarTimer?.cancel();
    try {
      return await command();
    } finally {
      _commands--;
      if (!_disposed) _restartToolbarTimer();
    }
  }

  void _restartToolbarTimer({int times = 1}) {
    _toolbarTimer?.cancel();
    if (_commands > 0) return;
    final delay = _settings.toolbarDelay;
    if (!_isToolbarShown || delay == null || !_canHideToolbar) return;
    _toolbarTimer = Timer(delay * times, hideToolbar);
  }

  /// Opens or closes the details and remembers it.
  Future<void> setDetailsOpen({required bool isOpen}) async {
    if (isOpen == _isDetailsOpen) return;
    _isDetailsOpen = isOpen;
    notifyListeners();
    await _store.write(_detailsKey, isOpen ? _yes : 'no');
  }

  /// The user twisted a photo. The hint is not needed any more.
  Future<void> twisted() async {
    if (_hasTwisted) return;
    _hasTwisted = true;
    notifyListeners();
    await _store.write(_twistedKey, _yes);
  }

  /// Starts the slideshow. From the viewer it goes to the next photo at once (VIE-18).
  void startSlideshow({required bool isAtNext}) {
    if (_list.isEmpty) return;
    _isSlideshow = true;
    hideToolbar();
    if (isAtNext) return _showNext();
    _waitForNext();
    notifyListeners();
  }

  /// Ends the slideshow.
  void stopSlideshow() {
    if (!_isSlideshow) return;
    _isSlideshow = false;
    _slideshowTimer?.cancel();
    notifyListeners();
  }

  /// The video of a slideshow ended or cannot be played (VIE-20).
  void videoFinished() {
    if (_isSlideshow) _showNext();
  }

  void _showNext() {
    if (!_list.isEmpty) _show((_index + 1) % _list.length);
  }

  void _waitForNext() {
    _slideshowTimer?.cancel();
    if (_isSlideshow && current?.kind == PhotoKind.image) {
      _slideshowTimer = Timer(_settings.slideshowInterval, _showNext);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _toolbarTimer?.cancel();
    _slideshowTimer?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
