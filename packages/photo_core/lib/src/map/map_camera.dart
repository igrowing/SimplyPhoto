import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/places/geo_math.dart';

/// Pixels of the whole world at zoom 0.
const _worldSize = 512.0;

/// Farther north and south a square map of the world shows nothing.
const _limit = 85.051129;

/// Smallest and largest zoom of the map.
const mapZoomRange = (0.0, 19.0);

/// The place of a [longitude] on a square map of the world, from 0 in the west to 1 in the east.
double mapX(double longitude) => (longitude + 180) / 360;

/// The place of a [latitude] on a square map of the world, from 0 in the north to 1 in the south.
double mapY(double latitude) {
  final sine = math.sin(latitude.clamp(-_limit, _limit) * math.pi / 180);
  return 0.5 - math.log((1 + sine) / (1 - sine)) / (4 * math.pi);
}

/// The longitude at [mapX].
double longitudeAt(double x) => wrapLongitude(x * 360 - 180);

/// The latitude at [mapY].
double latitudeAt(double y) => 90 - 360 * math.atan(math.exp((y - 0.5) * 2 * math.pi)) / math.pi;

/// Which part of the world the map shows, together with its size on the screen. North is always up.
class MapCamera {
  /// Creates it.
  const MapCamera({required this.latitude, required this.longitude, required this.zoom});

  /// The camera that shows all of [area] on a map of [width] and [height], with [margin] on each side.
  factory MapCamera.showing(
    PhotoArea area, {
    required double width,
    required double height,
    double margin = 0,
    double maxZoom = 15,
  }) {
    final (west, top) = (mapX(area.west ?? -180), mapY(area.north ?? _limit));
    final (right, bottom) = (mapX(area.east ?? 180), mapY(area.south ?? -_limit));
    final east = right < west ? right + 1 : right;
    double zoomFor(double part, double size) =>
        part <= 0 ? maxZoom : math.log(math.max(1, size - 2 * margin) / (part * _worldSize)) / math.ln2;
    final zoom = math.min(zoomFor(east - west, width), zoomFor(bottom - top, height));
    return MapCamera(
      latitude: latitudeAt((top + bottom) / 2),
      longitude: longitudeAt((west + east) / 2),
      zoom: zoom.clamp(mapZoomRange.$1, maxZoom),
    );
  }

  /// Latitude of the middle.
  final double latitude;

  /// Longitude of the middle.
  final double longitude;

  /// 0 shows the world in 512 pixels, and each step doubles that.
  final double zoom;

  /// Width and height of the whole world in pixels.
  double get worldSize => _worldSize * math.pow(2, zoom);

  /// Where a position is on a map of [width] and [height]: the nearest one, as the world repeats itself.
  (double, double) toScreen(double x, double y, {required double width, required double height}) {
    var aside = x - mapX(longitude);
    aside -= aside.roundToDouble();
    return (width / 2 + aside * worldSize, height / 2 + (y - mapY(latitude)) * worldSize);
  }

  /// The position at a point of a map of [width] and [height].
  (double, double) positionAt(double left, double top, {required double width, required double height}) => (
    latitudeAt((mapY(latitude) + (top - height / 2) / worldSize).clamp(0, 1)),
    longitudeAt(mapX(longitude) + (left - width / 2) / worldSize),
  );

  /// The part of the world on a map of [width] and [height] (`MAP-24`).
  PhotoArea areaOn({required double width, required double height}) {
    final (north, west) = positionAt(0, 0, width: width, height: height);
    final (south, east) = positionAt(width, height, width: width, height: height);
    final isWorld = width >= worldSize;
    return PhotoArea(south: south, north: north, west: isWorld ? -180 : west, east: isWorld ? 180 : east);
  }

  @override
  bool operator ==(Object other) =>
      other is MapCamera && other.latitude == latitude && other.longitude == longitude && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(latitude, longitude, zoom);
}

/// Where photos were taken. Compact, as it may hold tens of thousands.
class PhotoPositions {
  /// Creates it from columns of equal length.
  PhotoPositions({required this.ids, required this.latitudes, required this.longitudes}) {
    if (latitudes.length != ids.length || longitudes.length != ids.length) {
      throw ArgumentError('The columns must have the same length');
    }
  }

  /// Without photos.
  PhotoPositions.empty() : this(ids: Int64List(0), latitudes: Float64List(0), longitudes: Float64List(0));

  /// Values of `PhotoId`.
  final Int64List ids;

  /// Degrees.
  final Float64List latitudes;

  /// Degrees.
  final Float64List longitudes;

  /// The longitudes as [mapX] has them.
  late final Float64List xs = Float64List.fromList([for (final longitude in longitudes) mapX(longitude)]);

  /// The latitudes as [mapY] has them.
  late final Float64List ys = Float64List.fromList([for (final latitude in latitudes) mapY(latitude)]);

  /// Number of photos.
  int get length => ids.length;

  /// Whether there are no photos.
  bool get isEmpty => ids.isEmpty;

  /// The smallest area with all of them, `null` if there are none.
  PhotoArea? get area => areaOf(latitudes, longitudes);
}
