/// How a photo of a slideshow lies over its place of rest (`VIE-36`).
class SlidePose {
  /// Creates a pose.
  const SlidePose({required this.zoom, required this.x, required this.y});

  /// The photo lies as it does without a slideshow.
  static const rest = SlidePose(zoom: 1, x: 0, y: 0);

  /// How much larger the photo is than at rest.
  final double zoom;

  /// How far it is moved to the right, as a share of its width at rest.
  final double x;

  /// How far it is moved down, as a share of its height at rest.
  final double y;

  @override
  bool operator ==(Object other) => other is SlidePose && other.zoom == zoom && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(zoom, x, y);

  @override
  String toString() => 'SlidePose($zoom, $x, $y)';
}

/// The movement of a photo from one pose to another (`VIE-36`).
class SlideMotion {
  /// Creates a movement.
  const SlideMotion({required this.from, required this.to});

  /// The movement of photo number [count] since the slideshow began, which is shown for [duration].
  ///
  /// The first photo grows, so that it begins at rest. After it photos shrink and grow in turn, each to another side.
  factory SlideMotion.of(int count, {required Duration duration}) {
    if (count < 0) throw ArgumentError.value(count, 'count', 'must not be negative');
    final seconds = duration.inMilliseconds / Duration.millisecondsPerSecond;
    // The same calm speed for each time, but always to be seen and never cutting off much.
    final growth = (seconds * _growthPerSecond).clamp(_leastGrowth, _mostGrowth);
    final (sideX, sideY) = _sides[count % _sides.length];
    // A photo that is larger by this share reaches half of it over each edge of its place of rest.
    final large = SlidePose(zoom: 1 + growth, x: sideX * growth / 2, y: sideY * growth / 2);
    return count.isEven ? SlideMotion(from: SlidePose.rest, to: large) : SlideMotion(from: large, to: SlidePose.rest);
  }

  static const _growthPerSecond = 0.04;
  static const _leastGrowth = 0.04;
  static const _mostGrowth = 0.2;

  /// Where photos drift, at most 1 each way. An odd number, so that each side is met growing and shrinking.
  static const _sides = <(double, double)>[(0.9, 0.3), (-0.5, 0.9), (-0.9, -0.4), (0.6, -0.9), (-0.9, 0.5)];

  /// Where the movement begins.
  final SlidePose from;

  /// Where it ends.
  final SlidePose to;

  /// The pose at [progress], from 0 to 1.
  SlidePose at(double progress) {
    double between(double a, double b) => a + (b - a) * progress;
    return SlidePose(zoom: between(from.zoom, to.zoom), x: between(from.x, to.x), y: between(from.y, to.y));
  }
}
