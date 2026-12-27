import 'dart:typed_data';

import 'package:photo_core/src/map/map_camera.dart';
import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/places/geo_math.dart';

/// Photos shown by one pin (`MAP-8`).
class PhotoPin {
  PhotoPin._(this._photos, this._members, this.x, this.y);

  final PhotoPositions _photos;

  /// Indexes into [_photos].
  final List<int> _members;

  /// Its place on the map of the world, see [mapX]. The middle of its photos.
  final double x;

  /// Its place on the map of the world, see [mapY].
  final double y;

  /// Number of its photos.
  int get count => _members.length;

  /// Values of `PhotoId` of its photos.
  Int64List get ids => Int64List.fromList([for (final member in _members) _photos.ids[member]]);

  /// The smallest area with its photos.
  PhotoArea get area =>
      areaOf(
        [for (final member in _members) _photos.latitudes[member]],
        [for (final member in _members) _photos.longitudes[member]],
      ) ??
      (throw StateError('A pin has photos'));

  /// The exact position of the photo nearest to the pin (`MAP-23`).
  (double, double) get position {
    var (nearest, distance) = (_members.first, double.infinity);
    for (final member in _members) {
      final next = _square(_photos.xs[member] - x) + _square(_photos.ys[member] - y);
      if (next < distance) (nearest, distance) = (member, next);
    }
    return (_photos.latitudes[nearest], _photos.longitudes[nearest]);
  }

  static double _square(double value) => value * value;
}

class _Group {
  _Group(this.members, this.x, this.y);

  final List<int> members;
  double x;
  double y;
  bool isGone = false;

  void take(_Group other) {
    final (own, more) = (members.length, other.members.length);
    x = (x * own + other.x * more) / (own + more);
    y = (y * own + other.y * more) / (own + more);
    members.addAll(other.members);
    other.isGone = true;
  }
}

/// The pins for [photos] on a map of [width] and [height] (`MAP-8`). A pin is [pinWidth] wide and [pinHeight] high, and no
/// two overlap: those that would are one. Pins just outside the map are included.
List<PhotoPin> mergePins(
  PhotoPositions photos,
  MapCamera camera, {
  required double width,
  required double height,
  required double pinWidth,
  required double pinHeight,
}) {
  final world = camera.worldSize;
  // The world side by side with itself: everything is measured from the middle of the map.
  final (middleX, middleY) = (mapX(camera.longitude), mapY(camera.latitude));
  final (reachX, reachY) = ((width / 2 + pinWidth) / world, (height / 2 + pinHeight) / world);
  // The cells belong to the world, not to the screen, so that pins stay as they are while the map is moved.
  final (cellX, cellY) = (pinWidth / world, pinHeight / world);
  final cells = <(int, int), _Group>{};
  final (xs, ys) = (photos.xs, photos.ys);
  for (var i = 0; i < photos.length; i++) {
    final y = ys[i];
    if ((y - middleY).abs() > reachY) continue;
    var aside = xs[i] - middleX;
    aside -= aside.roundToDouble();
    if (aside.abs() > reachX) continue;
    final x = middleX + aside;
    final cell = cells.putIfAbsent(((x / cellX).floor(), (y / cellY).floor()), () => _Group([], 0, 0));
    cell.members.add(i);
    cell
      ..x += x
      ..y += y;
  }
  for (final cell in cells.values) {
    cell
      ..x /= cell.members.length
      ..y /= cell.members.length;
  }
  // The large ones take in the small ones. A merged pin moves, and may then touch another.
  var groups = cells.values.toList()..sort((a, b) => b.members.length.compareTo(a.members.length));
  for (var hasMerged = true; hasMerged;) {
    hasMerged = false;
    final places = <(int, int), List<_Group>>{};
    for (final group in groups) {
      final (column, row) = ((group.x / cellX).floor(), (group.y / cellY).floor());
      _Group? other;
      for (var dx = -1; dx <= 1 && other == null; dx++) {
        for (var dy = -1; dy <= 1 && other == null; dy++) {
          for (final near in places[(column + dx, row + dy)] ?? const <_Group>[]) {
            if ((near.x - group.x).abs() < cellX && (near.y - group.y).abs() < cellY) {
              other = near;
              break;
            }
          }
        }
      }
      if (other == null) {
        places.putIfAbsent((column, row), () => []).add(group);
      } else {
        other.take(group);
        hasMerged = true;
      }
    }
    if (hasMerged) groups = groups.where((group) => !group.isGone).toList();
  }
  return [for (final group in groups) PhotoPin._(photos, group.members, group.x, group.y)];
}

/// The number on a pin, `12k` from 10 000 on (`MAP-8`).
String pinLabel(int count) => count < 10000 ? '$count' : '${count ~/ 1000}k';
