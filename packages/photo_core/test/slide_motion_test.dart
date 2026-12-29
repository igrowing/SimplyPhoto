import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  const times = [Duration(milliseconds: 500), Duration(milliseconds: 1500), Duration(seconds: 30)];

  test('VIE-36 a moving photo always covers its place of rest', () {
    for (final duration in times) {
      for (var count = 0; count < 20; count++) {
        final motion = SlideMotion.of(count, duration: duration);
        for (var step = 0; step <= 10; step++) {
          final pose = motion.at(step / 10);
          final reach = (pose.zoom - 1) / 2 + 1e-9;
          expect(pose.x.abs(), lessThanOrEqualTo(reach), reason: '$count at $step: $pose');
          expect(pose.y.abs(), lessThanOrEqualTo(reach), reason: '$count at $step: $pose');
        }
      }
    }
  });

  test('VIE-36 the first photo begins at rest, then photos shrink and grow in turn, each to another side', () {
    final motions = [for (var i = 0; i < 11; i++) SlideMotion.of(i, duration: times[1])];
    expect(motions.first.from, SlidePose.rest);
    for (var i = 0; i < motions.length; i++) {
      final motion = motions[i];
      expect(motion.to.zoom > motion.from.zoom, i.isEven);
      if (i == 0) continue;
      SlidePose large(SlideMotion motion) => motion.to == SlidePose.rest ? motion.from : motion.to;
      expect((large(motion).x, large(motion).y), isNot((large(motions[i - 1]).x, large(motions[i - 1]).y)));
    }
    expect({for (final motion in motions.take(10)) (motion.from, motion.to)}, hasLength(10));
  });

  test('VIE-36 the movement is even, small and longer for photos shown longer', () {
    final motions = [for (final duration in times) SlideMotion.of(0, duration: duration)];
    expect(motions[1].at(0.5).zoom - 1, closeTo((motions[1].to.zoom - 1) / 2, 1e-9));
    final zooms = [for (final motion in motions) motion.to.zoom];
    expect(zooms, orderedEquals([...zooms]..sort()));
    expect((zooms.first > 1.03, zooms.last <= 1.2), (true, true));
  });

  test('VIE-36 a negative number is refused', () {
    expect(() => SlideMotion.of(-1, duration: times.first), throwsArgumentError);
  });
}
