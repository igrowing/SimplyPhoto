import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  test('VID-9 the button leads through four speeds and back to the usual one', () {
    final speeds = [videoSpeeds.first];
    for (var i = 0; i < 4; i++) {
      speeds.add(nextVideoSpeed(speeds.last));
    }
    expect(speeds.map(formatSpeed), ['1x', '1.5x', '2x', '3x', '1x']);
  });

  test('VID-10 holding doubles the chosen speed, but not above 3x', () {
    expect(videoSpeeds.map(heldVideoSpeed), [2, 3, 3, 3]);
  });

  test('VID-13 a video goes on where it was stopped, unless it was at its end', () {
    Duration? place(int position) => placeToResume(Duration(seconds: position), length: const Duration(seconds: 60));
    expect([place(0), place(1), place(56)], [null, const Duration(seconds: 1), const Duration(seconds: 56)]);
    expect([place(57), place(60), place(90)], [null, null, null]);
    expect(placeToResume(const Duration(seconds: 1), length: const Duration(seconds: 2)), isNull);
  });
}
