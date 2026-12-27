import 'dart:math' as math;

import 'package:photo_core/src/photo_filter.dart';

const _earthRadius = 6371000.0;

/// Length of a degree of latitude.
const metresPerDegree = _earthRadius * math.pi / 180;

double _radians(double degrees) => degrees * math.pi / 180;

/// Distance in metres between two positions in degrees.
double distanceBetween(double latitude, double longitude, double otherLatitude, double otherLongitude) {
  final north = math.sin(_radians(otherLatitude - latitude) / 2);
  final east = math.sin(_radians(otherLongitude - longitude) / 2);
  final part = north * north + math.cos(_radians(latitude)) * math.cos(_radians(otherLatitude)) * east * east;
  return 2 * _earthRadius * math.asin(math.min(1, math.sqrt(part)));
}

/// [longitude] brought between -180 and 180.
double wrapLongitude(double longitude) {
  final wrapped = (longitude + 180) % 360 - 180;
  return wrapped == -180 && longitude > 0 ? 180 : wrapped;
}

/// The area at least [radius] metres around a position.
PhotoArea areaAround(double latitude, double longitude, double radius) {
  final height = radius / metresPerDegree;
  final (south, north) = (math.max(-90.0, latitude - height), math.min(90.0, latitude + height));
  final width = height / math.max(0.01, math.cos(_radians(latitude)));
  return width >= 180
      ? PhotoArea(south: south, north: north, west: -180, east: 180)
      : PhotoArea(
          south: south,
          north: north,
          west: wrapLongitude(longitude - width),
          east: wrapLongitude(longitude + width),
        );
}

/// The smallest area with all positions, also across the 180th meridian. `null` without any.
PhotoArea? areaOf(List<double> latitudes, List<double> longitudes) {
  if (latitudes.isEmpty) return null;
  final sorted = [...longitudes]..sort();
  // The area is what remains beside the widest gap.
  var (gap, west) = (sorted.first + 360 - sorted.last, 0);
  for (var i = 1; i < sorted.length; i++) {
    if (sorted[i] - sorted[i - 1] > gap) (gap, west) = (sorted[i] - sorted[i - 1], i);
  }
  return PhotoArea(
    south: latitudes.reduce(math.min),
    north: latitudes.reduce(math.max),
    west: sorted[west],
    east: sorted[(west - 1) % sorted.length],
  );
}
