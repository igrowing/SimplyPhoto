import 'dart:convert';

import 'package:photo_core/src/map/map_camera.dart';
import 'package:photo_core/src/photo_filter.dart';

/// Number of positions remembered for the position editor (`EDT-9`).
const rememberedPositions = 25;

/// What the map picker remembers (`MAP-25`).
class MapMemory {
  /// Creates it.
  const MapMemory({this.camera, this.filter = const PhotoFilter(), this.positions = const []});

  /// Reads what [encode] made. Throws a [FormatException] for anything else.
  factory MapMemory.decode(String text) {
    final Object? json = jsonDecode(text);
    if (json case {'version': 1, 'filter': final Object filter, 'positions': final List<Object?> positions}) {
      return MapMemory(
        camera: switch (json) {
          {'latitude': final num latitude, 'longitude': final num longitude, 'zoom': final num zoom}
              when _isPosition(latitude, longitude) && zoom >= mapZoomRange.$1 && zoom <= mapZoomRange.$2 =>
            MapCamera(latitude: latitude.toDouble(), longitude: longitude.toDouble(), zoom: zoom.toDouble()),
          {'latitude': _} => throw FormatException('Not a place on the map', text),
          _ => null,
        },
        filter: PhotoFilter.fromJson(filter),
        positions: [
          for (final position in positions)
            switch (position) {
              [final num latitude, final num longitude] when _isPosition(latitude, longitude) => (
                latitude.toDouble(),
                longitude.toDouble(),
              ),
              _ => throw FormatException('Not a position', position),
            },
        ],
      );
    }
    throw FormatException('Not the memory of the map', text);
  }

  static bool _isPosition(num latitude, num longitude) => latitude.abs() <= 90 && longitude.abs() <= 180;

  /// The part of the map shown last, `null` before the first use.
  final MapCamera? camera;

  /// The filter of the picker itself (`FIL-9`).
  final PhotoFilter filter;

  /// The positions given to photos last, the newest first.
  final List<(double, double)> positions;

  /// With another part of the map and another filter.
  MapMemory showing(MapCamera camera, PhotoFilter filter) =>
      MapMemory(camera: camera, filter: filter, positions: positions);

  /// With [position] as the newest one.
  MapMemory using((double, double) position) => MapMemory(
    camera: camera,
    filter: filter,
    positions: [position, ...positions.where((other) => other != position)].take(rememberedPositions).toList(),
  );

  /// As a text.
  String encode() => jsonEncode({
    'version': 1,
    if (camera case final camera?) ...{'latitude': camera.latitude, 'longitude': camera.longitude, 'zoom': camera.zoom},
    'filter': filter.toJson(),
    'positions': [
      for (final (latitude, longitude) in positions) [latitude, longitude],
    ],
  });
}
