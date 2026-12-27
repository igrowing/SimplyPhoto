import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/map_colors.dart';

/// Moves a map that is on the screen.
abstract interface class MapControl {
  /// Shows [camera], with a short movement if it [isAnimated].
  Future<void> moveTo(MapCamera camera, {required bool isAnimated});
}

/// What a map shows and what it reports.
class MapSurfaceView {
  /// Creates it.
  const MapSurfaceView({
    required this.start,
    required this.isDark,
    required this.isPaused,
    required this.onReady,
    required this.onCamera,
    required this.onImage,
    required this.onLoaded,
    required this.onFailed,
    required this.onTap,
  });

  /// What the map shows first. Later values have no effect.
  final MapCamera start;

  /// Whether the colours are dark.
  final bool isDark;

  /// Whether the map is out of sight, and neither draws nor loads.
  final bool isPaused;

  /// Called when the map can be moved.
  final ValueChanged<MapControl> onReady;

  /// Called for each movement.
  final ValueChanged<MapCamera> onCamera;

  /// Called when an image arrived from the internet.
  final VoidCallback onImage;

  /// Called when nothing more is expected: everything in view is there or could not be loaded.
  final void Function({required bool isOnline}) onLoaded;

  /// Called when something could not be loaded.
  final void Function({required bool isOnline}) onFailed;

  /// Called with the latitude and longitude the user tapped.
  final void Function(double latitude, double longitude) onTap;
}

/// Draws the map images.
abstract interface class MapSurface {
  /// Whether the phone can draw the map.
  Future<bool> isSupported();

  /// The map as a widget. It fills the space it gets. Only a map on the screen goes online (PRD-2).
  Widget build(MapSurfaceView view);
}

/// The address of the map images. Nothing else in the app has an address of a server (PRD-2).
///
/// It belongs to OpenFreeMap, which needs no key and gives no guarantee (MAP-1).
const _styles = (
  light: 'https://tiles.openfreemap.org/styles/liberty',
  dark: 'https://tiles.openfreemap.org/styles/dark',
);

/// [MapSurface] with MapLibre and OpenFreeMap.
class OpenFreeMapSurface implements MapSurface {
  /// Creates the adapter.
  const OpenFreeMapSurface();

  static const _channel = MethodChannel('simplyphoto/places');

  @override
  Future<bool> isSupported() async =>
      await _channel.invokeMethod<bool>('hasMapGraphics') ?? (throw PlatformException(code: 'empty'));

  @override
  Widget build(MapSurfaceView view) {
    // The app names itself, and nothing else (MAP-28).
    ml.MapLibreNetwork.userAgent = 'SimplyPhoto';
    return _OpenFreeMap(view);
  }
}

class _Control implements MapControl {
  const _Control(this._controller);

  final ml.MapController _controller;

  @override
  Future<void> moveTo(MapCamera camera, {required bool isAnimated}) async {
    final update = _update(camera);
    if (isAnimated) {
      await _controller.animateCamera(
        update,
        animation: const ml.CameraAnimation.ease(duration: Duration(milliseconds: 400)),
      );
    } else {
      await _controller.moveCamera(update);
    }
  }
}

ml.CameraUpdate _update(MapCamera camera) => ml.CameraUpdate.position(
  center: ml.Geographic(lon: camera.longitude, lat: camera.latitude),
  zoom: camera.zoom,
);

class _OpenFreeMap extends StatelessWidget {
  const _OpenFreeMap(this.view);

  final MapSurfaceView view;

  /// Whether the phone has a connection, as far as it knows.
  static bool get _isOnline => ml.MapLibreNetwork.deviceOnline ?? true;

  @override
  Widget build(BuildContext context) => ml.MapLibreMap(
    paused: view.isPaused,
    options: ml.MapOptions(
      style: ml.MapStyle.url(view.isDark ? _styles.dark : _styles.light),
      initCamera: _update(view.start),
      minZoom: mapZoomRange.$1,
      maxZoom: mapZoomRange.$2,
      maxPitch: const ml.PitchLimit.fixed(0),
      bearingLimit: const ml.BearingLimit.locked(),
      loadColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    ),
    onMapCreated: (controller) => view.onReady(_Control(controller)),
    // Also called after a change of the theme.
    onStyleLoaded: view.isDark ? lightenDarkMap : null,
    onCameraMove: (event) {
      final ml.CameraPosition(:center, :zoom) = event.camera;
      view.onCamera(MapCamera(latitude: center.lat, longitude: wrapLongitude(center.lon), zoom: zoom));
    },
    onIdle: (_) => view.onLoaded(isOnline: _isOnline),
    onError: (_) => view.onFailed(isOnline: _isOnline),
    // A missing tile is no error for `onError`.
    onTile: (event) => switch (event.operation) {
      ml.MapTileOperation.error => view.onFailed(isOnline: _isOnline),
      ml.MapTileOperation.loadFromNetwork => view.onImage(),
      _ => null,
    },
    onClick: (event) => view.onTap(event.point.lat, wrapLongitude(event.point.lon)),
  );
}
