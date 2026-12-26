import 'dart:math' as math;

/// Largest zoom of a photo that fills the screen.
const double maxZoom = 10;

const double _doubleTapZoom = 2.5;

/// A part of an upright photo, in fractions of its width and height.
typedef PhotoPart = ({double left, double top, double right, double bottom});

/// Where a photo lies in the viewer when it is turned, zoomed and moved. Offsets are those of the photo's centre
/// from the centre of the screen.
class ViewGeometry {
  /// Creates the geometry for a screen of [width] and [height] and a photo of the given [aspect] (width / height).
  ViewGeometry({required this.width, required this.height, required this.aspect}) {
    if (width <= 0 || height <= 0 || aspect <= 0) throw ArgumentError('Sizes must be positive');
  }

  /// Width of the screen.
  final double width;

  /// Height of the screen.
  final double height;

  /// Width of the upright photo divided by its height.
  final double aspect;

  /// Width of the photo when it fits the screen, not turned.
  double get photoWidth => math.min(width, height * aspect);

  /// Height of the photo when it fits the screen, not turned.
  double get photoHeight => photoWidth / aspect;

  (double, double) _turned(double angle) {
    final (cos, sin) = (math.cos(angle).abs(), math.sin(angle).abs());
    return (photoWidth * cos + photoHeight * sin, photoWidth * sin + photoHeight * cos);
  }

  /// Scale at which the photo, turned by [angle] radians, just fits the screen.
  double fitScale(double angle) {
    final (turnedWidth, turnedHeight) = _turned(angle);
    return math.min(width / turnedWidth, height / turnedHeight);
  }

  /// The farthest the photo may be moved at [zoom] without leaving an edge of it inside the screen.
  (double, double) maxOffset({required double angle, required double zoom}) {
    final (turnedWidth, turnedHeight) = _turned(angle);
    final scale = fitScale(angle) * zoom;
    return (math.max(0, (turnedWidth * scale - width) / 2), math.max(0, (turnedHeight * scale - height) / 2));
  }

  /// The offset ([x], [y]) brought back into what [maxOffset] allows.
  (double, double) clampOffset(double x, double y, {required double angle, required double zoom}) {
    final (maxX, maxY) = maxOffset(angle: angle, zoom: zoom);
    return (x.clamp(-maxX, maxX), y.clamp(-maxY, maxY));
  }

  /// The zoom after a double tap on a photo at [zoom]: in until the screen is filled well, or back.
  double doubleTapZoom({required double angle, required double zoom}) {
    if (zoom > 1.01) return 1;
    final (turnedWidth, turnedHeight) = _turned(angle);
    final scale = fitScale(angle);
    final cover = math.max(width / (turnedWidth * scale), height / (turnedHeight * scale));
    return math.max(_doubleTapZoom, cover).clamp(1, maxZoom);
  }

  /// The part of the upright photo on the screen, for a photo turned by [quarters] quarter turns clockwise.
  PhotoPart visiblePart({required int quarters, required double zoom, required double x, required double y}) {
    final scale = fitScale(quarters * math.pi / 2) * zoom;
    // Corners of the screen as seen from the photo's centre, turned back.
    var (left, top) = ((-width / 2 - x) / scale, (-height / 2 - y) / scale);
    var (right, bottom) = ((width / 2 - x) / scale, (height / 2 - y) / scale);
    for (var i = 0; i < quarters % 4; i++) {
      (left, top, right, bottom) = (top, -right, bottom, -left);
    }
    double part(double value, double size) => (value / size + 0.5).clamp(0, 1);
    return (
      left: part(left, photoWidth),
      top: part(top, photoHeight),
      right: part(right, photoWidth),
      bottom: part(bottom, photoHeight),
    );
  }
}
