import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';

/// What the map shows if there is nothing else to show (MAP-25).
const europe = PhotoArea(south: 35, north: 70, west: -11, east: 41);

/// Width and height of a pin in logical pixels, wide enough for a finger.
const pinSize = 48.0;

/// A condition shown on the map (MAP-20).
class MapLabel {
  /// Creates it.
  const MapLabel(this.condition, {required this.isRemoved});

  /// Which one.
  final FilterCondition condition;

  /// Whether it was removed a moment ago and can still be brought back (MAP-21).
  final bool isRemoved;
}

/// State of a map with photos (17.1, 17.2).
class PhotoMapController extends ChangeNotifier {
  /// Creates the state of a map with the photos of [source]. It opens at [start], otherwise with all photos in view.
  PhotoMapController({
    required this._photos,
    required this._places,
    required this._location,
    required this._source,
    this.start,
  }) {
    _changes = _photos.changes.listen((_) => unawaited(_read()));
  }

  static final _log = Logger('PhotoMapController');
  static const _rest = Duration(milliseconds: 200);
  static const _undoTime = Duration(seconds: 6);

  /// Free space around the photos when all are to be seen.
  static const _margin = 48.0;

  /// Zoom of a single photo or place, and the smallest zoom for the user's position (MAP-18).
  static const _streetZoom = 15.0;

  final PhotoRepository _photos;
  final PlaceFinder _places;
  final LocationService _location;

  /// Where the map opens, if not with all photos in view.
  final MapCamera? start;

  late final StreamSubscription<void> _changes;
  bool _isDisposed = false;

  void _notify() {
    if (!_isDisposed) notifyListeners();
  }

  // ---- The photos and their pins

  PhotoSource _source;

  /// Which photos are on the map.
  PhotoSource get source => switch (_source) {
    FilteredPhotos(:final filter) when _removed.isNotEmpty => FilteredPhotos(filterWithout(filter, _removed.keys)),
    final source => source,
  };

  /// The filter of the photos, an empty one if they were chosen in another way.
  PhotoFilter get filter => switch (source) {
    FilteredPhotos(:final filter) => filter,
    _ => const PhotoFilter(),
  };

  /// Shows other photos. The map stays where it is.
  Future<void> show(PhotoSource source) {
    _forgetRemoved();
    _source = source;
    return _read();
  }

  /// The conditions removed a moment ago, with the time that is left to bring them back.
  final _removed = <PhotoFilter, Timer>{};

  void _forgetRemoved() {
    for (final timer in _removed.values) {
      timer.cancel();
    }
    _removed.clear();
  }

  /// The conditions of the filter (MAP-20).
  List<MapLabel> get labels => switch (_source) {
    FilteredPhotos(:final filter) => [
      for (final condition in conditionsOf(filter))
        MapLabel(condition, isRemoved: _removed.containsKey(condition.only)),
    ],
    _ => const [],
  };

  /// Removes a condition, or brings it back within 6 seconds (MAP-21).
  void tapLabel(MapLabel label) {
    final only = label.condition.only;
    if (label.isRemoved) {
      _removed.remove(only)?.cancel();
    } else {
      _removed[only] = Timer(_undoTime, () {
        _removed.remove(only);
        if (_source case FilteredPhotos(:final filter)) _source = FilteredPhotos(filterWithout(filter, [only]));
        _notify();
      });
    }
    _notify();
    unawaited(_read());
  }

  int _request = 0;

  /// The photos with a position, `null` until they are known.
  PhotoPositions? get positions => _positions;
  PhotoPositions? _positions;

  /// Whether reading the photos failed.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  /// Reads the photos for the first time.
  Future<void> load() => _read();

  Future<void> _read() async {
    final request = ++_request;
    PhotoPositions? found;
    try {
      found = await _photos.positions(source);
    } on Exception catch (e, s) {
      _log.severe('The positions of the photos could not be read', e, s);
    }
    // A later request makes this answer worthless.
    if (_isDisposed || request != _request) return;
    _hasFailed = found == null;
    if (found != null) {
      final area = found.area;
      final wasEmpty = _positions?.isEmpty ?? false;
      _positions = found;
      // The map opened before the library knew the photos.
      if (wasEmpty && area != null && !_wasMoved && start == null) unawaited(_showArea(area));
      _mergePins();
    }
    _notify();
  }

  /// The pins (MAP-8).
  List<PhotoPin> get pins => _pins;
  List<PhotoPin> _pins = const [];

  void _mergePins() {
    final (positions, camera) = (_positions, _camera);
    if (positions == null || camera == null || _size.isEmpty) return;
    _pins = mergePins(
      positions,
      camera,
      width: _size.width,
      height: _size.height,
      pinWidth: pinSize,
      pinHeight: pinSize,
    );
  }

  /// Values of [PhotoId] of the photos in the visible part of the map (MAP-26).
  Int64List get visibleIds {
    final (positions, camera) = (_positions, _camera);
    if (positions == null || camera == null) return Int64List(0);
    final Size(:width, :height) = _size;
    return Int64List.fromList([
      for (var i = 0; i < positions.length; i++)
        if (camera.toScreen(positions.xs[i], positions.ys[i], width: width, height: height) case (final left, final top)
            when left >= 0 && left <= width && top >= 0 && top <= height)
          positions.ids[i],
    ]);
  }

  // ---- The part of the world on the screen

  MapControl? _control;
  Size _size = Size.zero;
  Timer? _restTimer;
  bool _wasMoved = false;

  /// What the map shows, `null` until its size and the photos are known.
  MapCamera? get camera => _camera;
  MapCamera? _camera;

  /// Size of the map on the screen.
  Size get size => _size;

  /// The part of the world on the screen, `null` until it is known (MAP-24).
  PhotoArea? get visibleArea => _camera?.areaOn(width: _size.width, height: _size.height);

  /// Takes the size of the map on the screen, and returns what it is to show. `null` as long as the photos are not
  /// known. May be called while building.
  MapCamera? layOut(Size size) {
    if (size.isEmpty) return _camera;
    if (size != _size) {
      _size = size;
      if (_camera != null) _onMoved();
    }
    final positions = _positions;
    if (_camera != null || positions == null) return _camera;
    _camera = start ?? _showing(positions.area ?? europe);
    _mergePins();
    return _camera;
  }

  MapCamera _showing(PhotoArea area) =>
      MapCamera.showing(area, width: _size.width, height: _size.height, margin: _margin, maxZoom: _streetZoom);

  /// The map is there.
  void attach(MapControl control) {
    _control = control;
    // It may have been asked to move before.
    if (_waiting case final camera?) unawaited(_moveTo(camera));
    _waiting = null;
  }

  MapCamera? _waiting;

  /// The map has moved.
  void follow(MapCamera camera) {
    if (camera == _camera) return;
    _camera = camera;
    _onMoved();
    _notify();
  }

  void _onMoved() {
    _restTimer?.cancel();
    // About 0.2 s after the last movement (MAP-9).
    _restTimer = Timer(_rest, () {
      _mergePins();
      _notify();
    });
  }

  Future<void> _moveTo(MapCamera camera) async {
    _wasMoved = true;
    final control = _control;
    if (control == null) {
      _waiting = camera;
      return;
    }
    try {
      await control.moveTo(camera, isAnimated: true);
    } on Exception catch (e, s) {
      _log.warning('The map could not be moved', e, s);
    }
  }

  Future<void> _showArea(PhotoArea area) => _moveTo(_showing(area));

  /// Shows all photos of [pin] (MAP-11).
  Future<void> zoomTo(PhotoPin pin) => _showArea(pin.area);

  // ---- The images of the map

  /// Whether map images are missing (MAP-1).
  bool get isOffline => _isOffline;
  bool _isOffline = false;

  /// Whether the phone had a connection when an image was missing, so that the fault is with the server.
  bool _wasOnline = false;

  /// An image could not be loaded.
  void onFailed({required bool isOnline}) {
    _wasOnline = isOnline;
    _setOffline(value: true);
  }

  /// An image arrived from the internet.
  void onImage() => _setOffline(value: false);

  /// The map expects no more images. If the phone is online again, those that were missing are out of view.
  void onLoaded({required bool isOnline}) {
    if (isOnline && !_wasOnline) _setOffline(value: false);
  }

  void _setOffline({required bool value}) {
    if (_isOffline == value) return;
    _isOffline = value;
    _notify();
  }

  // ---- Searching a place

  /// Number of suggestions (MAP-13).
  static const _suggestions = 6;

  int _search = 0;

  /// Places for the text typed last.
  List<PlaceHit> get hits => _hits;
  List<PlaceHit> _hits = const [];

  /// The text no place was found for (MAP-17).
  String? get notFound => _notFound;
  String? _notFound;

  /// Makes the list of places ready.
  Future<void> prepareSearch() async {
    try {
      await _places.prepareSearch();
    }
    // The list is asked again for the first letter, which then reports it.
    // ignore: avoid_catches_without_on_clauses
    catch (e, s) {
      _log.severe('The place list is not ready', e, s);
    }
  }

  /// Looks for places called [text] while the user types.
  Future<List<PlaceHit>> suggest(String text) async {
    final search = ++_search;
    final name = text.trim();
    var found = const <PlaceHit>[];
    if (name.isNotEmpty) {
      try {
        found = await _places.search(name, limit: _suggestions);
      }
      // A damaged list must not end the map. The user sees that nothing is found, the log has the reason.
      // ignore: avoid_catches_without_on_clauses
      catch (e, s) {
        _log.severe('The place list could not be searched', e, s);
      }
    }
    if (_isDisposed || search != _search) return found;
    _hits = found;
    _notFound = null;
    _notify();
    return found;
  }

  /// Shows the best place called [text] (MAP-13). Returns it, or `null` if there is none.
  Future<PlaceHit?> searchFirst(String text) async {
    final name = text.trim();
    if (name.isEmpty) return null;
    final first = (await suggest(name)).firstOrNull;
    if (_isDisposed) return null;
    if (first != null) {
      choose(first);
    } else {
      _notFound = name;
      _notify();
    }
    return first;
  }

  /// Shows [hit] on the map.
  void choose(PlaceHit hit) {
    endSearch();
    unawaited(_showArea(hit.area));
  }

  /// Hides the suggestions.
  void endSearch() {
    _search++;
    if (_hits.isEmpty && _notFound == null) return;
    _hits = const [];
    _notFound = null;
    _notify();
  }

  // ---- Where the user is

  StreamSubscription<LocationState>? _following;
  bool _isWanted = false;
  bool _isVisible = false;

  /// Whether the next known position moves the map.
  bool _movesToUser = false;

  /// What is known about the user's position, `null` if nobody asked (MAP-19).
  LocationState? get location => _state;
  LocationState? _state;

  /// Moves the map to the user's position, now or as soon as it is known (MAP-18).
  void goToUser() {
    if (_state case final LocationFound place) return _showUser(place);
    _isWanted = true;
    _movesToUser = true;
    unawaited(_following?.cancel());
    _following = null;
    _follow();
  }

  /// The position is followed only while the map is seen (MAP-18).
  void setVisible({required bool isVisible}) {
    if (isVisible == _isVisible) return;
    _isVisible = isVisible;
    if (isVisible) return _follow();
    unawaited(_following?.cancel());
    _following = null;
    // The old position may be wrong when the map is seen again.
    if (_state != null) _state = null;
  }

  void _follow() {
    if (!_isWanted || !_isVisible || _following != null) return;
    _following = _location.follow().listen((state) {
      _state = state;
      switch (state) {
        case final LocationFound place when _movesToUser:
          _movesToUser = false;
          _showUser(place);
        case LocationRefused() || LocationOff():
          // Only the user asks again.
          _isWanted = false;
        case _:
      }
      _notify();
    }, onError: (Object e, StackTrace s) => _log.warning('The position of the phone is not known', e, s));
  }

  void _showUser(LocationFound place) {
    final zoom = _camera?.zoom ?? _streetZoom;
    unawaited(
      _moveTo(
        MapCamera(latitude: place.latitude, longitude: place.longitude, zoom: zoom < _streetZoom ? _streetZoom : zoom),
      ),
    );
  }

  @override
  void dispose() {
    _isDisposed = true;
    _forgetRemoved();
    _restTimer?.cancel();
    unawaited(_changes.cancel());
    unawaited(_following?.cancel());
    super.dispose();
  }
}
