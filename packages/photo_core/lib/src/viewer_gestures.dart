import 'dart:math' as math;

/// What a movement in the viewer means (`requirements.md`, 9.2).
enum ViewerSwipe {
  /// Too short or too slow. Nothing happens.
  none,

  /// The finger moved left: the photo on the right comes.
  left,

  /// The finger moved right: the photo on the left comes.
  right,

  /// The finger moved up.
  up,

  /// The finger moved down.
  down,
}

/// Shortest vertical swipe in logical pixels (`VIE-7`).
const double verticalSwipeLength = 48;

/// A vertical swipe is at least this many times as long as it is wide (`VIE-7`).
const double verticalSwipeRatio = 1.5;

/// Share of the width a slow drag must cover to turn the page (`VIE-6`).
const double pageDragShare = 0.15;

/// Longest duration of a flick (`VIE-6`).
const Duration flickDuration = Duration(milliseconds: 300);

const double _shortestFlick = 24;

/// Decides what a movement of one finger by ([dx], [dy]) within [duration] means on a screen [width] wide.
ViewerSwipe swipeOf({required double dx, required double dy, required Duration duration, required double width}) {
  if (dx.abs() > dy.abs()) {
    final isFlick = duration <= flickDuration && dx.abs() >= _shortestFlick;
    if (!isFlick && dx.abs() < width * pageDragShare) return ViewerSwipe.none;
    return dx < 0 ? ViewerSwipe.left : ViewerSwipe.right;
  }
  if (dy.abs() < verticalSwipeLength || dy.abs() < dx.abs() * verticalSwipeRatio) return ViewerSwipe.none;
  return dy < 0 ? ViewerSwipe.up : ViewerSwipe.down;
}

/// What two fingers do. Once decided it stays so until they are lifted (`VIE-8`).
enum TwoFingerGesture {
  /// Not clear yet.
  undecided,

  /// The fingers move apart or together.
  pinch,

  /// The fingers turn.
  twist,
}

/// Angle in radians after which the photo starts to turn (`VIE-8`).
const double twistStart = 12 * math.pi / 180;

const double _pinchStart = 0.08;

/// Decides between pinch and twist from the [scale] and [rotation] (radians) since the fingers touched.
TwoFingerGesture twoFingerGestureOf({required double scale, required double rotation}) {
  final twist = rotation.abs() / twistStart;
  final pinch = (scale - 1).abs() / _pinchStart;
  if (twist < 1 && pinch < 1) return TwoFingerGesture.undecided;
  return twist >= pinch ? TwoFingerGesture.twist : TwoFingerGesture.pinch;
}

/// The quarter turn nearest to [angle] in radians, as a number of quarter turns (`VIE-8`).
int nearestQuarter(double angle) => (angle / (math.pi / 2)).round();
