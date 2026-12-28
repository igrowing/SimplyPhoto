import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  ViewerSwipe swipe(double dx, double dy, int milliseconds) => swipeOf(
    dx: dx,
    dy: dy,
    duration: Duration(milliseconds: milliseconds),
    width: 400,
  );

  test('VIE-6 a page turns for a short flick or a drag of 15 % of the width', () {
    expect(swipe(-40, 5, 200), ViewerSwipe.left);
    expect(swipe(40, 5, 300), ViewerSwipe.right);
    expect(swipe(40, 5, 301), ViewerSwipe.none);
    expect(swipe(60, 5, 2000), ViewerSwipe.right);
    expect(swipe(59, 5, 2000), ViewerSwipe.none);
    expect(swipe(5, 0, 50), ViewerSwipe.none);
  });

  test('VIE-6, VIE-7 the longer direction decides', () {
    expect(swipe(100, 99, 200), ViewerSwipe.right);
    expect(swipe(99, 100, 200), ViewerSwipe.none);
    expect(swipe(66, 100, 200), ViewerSwipe.down);
    expect(swipe(0, -48, 900), ViewerSwipe.up);
    expect(swipe(0, -47, 100), ViewerSwipe.none);
  });

  test('VIE-8 twist starts after 12 degrees, and either twist or pinch wins', () {
    double degrees(double value) => value * math.pi / 180;
    expect(twoFingerGestureOf(scale: 1.03, rotation: degrees(11)), TwoFingerGesture.undecided);
    expect(twoFingerGestureOf(scale: 1.03, rotation: degrees(-12.1)), TwoFingerGesture.twist);
    expect(twoFingerGestureOf(scale: 1.1, rotation: degrees(5)), TwoFingerGesture.pinch);
    expect(twoFingerGestureOf(scale: 1.5, rotation: degrees(13)), TwoFingerGesture.pinch);
  });

  test('VIE-8 snaps to the nearest quarter turn', () {
    expect([44, 46, -46, 100, 170].map((d) => nearestQuarter(d * math.pi / 180)), [0, 1, -1, 1, 2]);
  });

  group('ViewGeometry', () {
    final geometry = ViewGeometry(width: 400, height: 800, aspect: 2);

    test('a photo fits the screen in every quarter turn', () {
      expect((geometry.photoWidth, geometry.photoHeight), (400, 200));
      expect(geometry.fitScale(0), closeTo(1, 1e-9));
      expect(geometry.fitScale(math.pi / 2), closeTo(2, 1e-9));
      expect(geometry.fitScale(math.pi), closeTo(1, 1e-9));
    });

    test('a zoomed photo cannot be moved out of the screen', () {
      expect(geometry.maxOffset(angle: 0, zoom: 1), (0, 0));
      expect(geometry.clampOffset(900, 900, angle: 0, zoom: 3), (400, 0));
      expect(geometry.clampOffset(-900, -900, angle: 0, zoom: 8), (-900, -400));
    });

    test('a double tap fills the screen, and a second one goes back', () {
      expect(geometry.doubleTapZoom(angle: 0, zoom: 1), closeTo(4, 1e-9));
      expect(geometry.doubleTapZoom(angle: 0, zoom: 4), 1);
      expect(ViewGeometry(width: 400, height: 800, aspect: 0.5).doubleTapZoom(angle: 0, zoom: 1), 2.5);
    });

    void expectPart(PhotoPart part, List<double> values) {
      for (final (i, value) in [part.left, part.top, part.right, part.bottom].indexed) {
        expect(value, closeTo(values[i], 1e-9), reason: 'edge $i');
      }
    }

    test('the visible part follows zoom, movement and turns', () {
      expectPart(geometry.visiblePart(quarters: 0, zoom: 1, x: 0, y: 0), [0, 0, 1, 1]);
      expectPart(geometry.visiblePart(quarters: 0, zoom: 8, x: 0, y: 0), [0.4375, 0.25, 0.5625, 0.75]);
      // Moved to the right, so the left end of the photo is seen.
      expectPart(geometry.visiblePart(quarters: 0, zoom: 4, x: 600, y: 0), [0, 0, 0.25, 1]);
      // Turned clockwise the left end of the photo is at the top.
      expectPart(geometry.visiblePart(quarters: 1, zoom: 2, x: 0, y: 400), [0, 0.25, 0.5, 0.75]);
      expectPart(geometry.visiblePart(quarters: 2, zoom: 4, x: 600, y: 0), [0.75, 0, 1, 1]);
      expectPart(geometry.visiblePart(quarters: -1, zoom: 2, x: 0, y: 400), [0.5, 0.25, 1, 0.75]);
    });
  });

  test('DET-9 the histogram counts each colour and the brightness', () {
    final histogram = Histogram.of(Uint8List.fromList([255, 0, 0, 255, 255, 255, 255, 255, 9, 9, 9, 0]));
    expect((histogram.red[255], histogram.red[0], histogram.green[0], histogram.blue[255]), (2, 0, 1, 1));
    expect((histogram.brightness[54], histogram.brightness[255], histogram.red[9]), (1, 1, 0));
    expect(histogram.peakOf([histogram.red, histogram.green, histogram.blue, histogram.brightness]), 1);
    expect(() => Histogram.of(Uint8List(5)), throwsArgumentError);
  });

  test('DET-9 the height follows the shown curves only', () {
    // Three pixels with no blue at all but one step above black, red spread out.
    final histogram = Histogram.of(Uint8List.fromList([10, 20, 1, 255, 10, 30, 1, 255, 40, 50, 1, 255]));
    expect(histogram.peakOf([histogram.red, histogram.blue]), 3);
    expect(histogram.peakOf([histogram.red]), 2);
    expect(histogram.peakOf(const []), 0);
  });

  test('DET-7 formats of the details', () {
    expect([1 / 250, 0.004003, 0.5, 0.8, 1, 2.5, 30].map((s) => formatShutter(s.toDouble())), [
      '1/250 s',
      '1/250 s',
      '1/2 s',
      '0.8 s',
      '1 s',
      '2.5 s',
      '30 s',
    ]);
    expect([0.66, -2, 0, 0.01].map((v) => formatCompensation(v.toDouble())), ['+0.7 EV', '−2 EV', '0 EV', '0 EV']);
    expect([128000, 999999, 17500000, 20000000].map(formatBitrate), [
      '128 kbit/s',
      '1000 kbit/s',
      '17.5 Mbit/s',
      '20 Mbit/s',
    ]);
    expect((formatAperture(1.79), formatFocalLength(50), formatFrameRate(29.97)), ('f/1.8', '50 mm', '29.97 fps'));
    expect(formatFocalLength(5.58, equivalent35mm: 27), '5.6 mm (27 mm)');
    expect(formatPosition(1.5, -2), '1.500000, -2.000000');
    expect(formatDayAndTime(DateTime.utc(2024, 5, 7, 8, 9, 1)), '2024-05-07 08:09:01');
  });

  test('DET-4 compressions have a readable name', () {
    expect(['video/avc', 'audio/mp4a-latm', 'video/webm'].map(mediaFormatName), ['H.264', 'AAC', 'WEBM']);
    expect(['video/mpeg1', 'audio/mpeg-l2'].map(mediaFormatName), ['MPEG-1', 'MP2']);
  });

  test('DET-4 the maker of a camera is not named twice', () {
    expect(cameraName('samsung', 'SM-S911B'), 'samsung SM-S911B');
    expect(cameraName('Canon', 'Canon EOS R6'), 'Canon EOS R6');
    expect((cameraName(null, 'X100'), cameraName('Sony ', null), cameraName(' ', null)), ('X100', 'Sony', null));
  });

  group('LibraryOptions', () {
    const camera = PhotoFolder(volume: 'primary', path: 'DCIM/Camera', count: 5);
    const other = PhotoFolder(volume: 'primary', path: 'DCIM/OpenCamera', count: 5);
    const card = PhotoFolder(volume: '1234-ABCD', path: 'DCIM/Camera', count: 5);

    test('CAM-4 folders can be added and taken away, on each storage by itself', () {
      final options = const LibraryOptions()
          .withCameraFolder(other, isIncluded: true)
          .withCameraFolder(camera, isIncluded: false);
      expect([camera, other, card].map(options.isInCameraTab), [false, true, true]);
      final back = options.withCameraFolder(other, isIncluded: false).withCameraFolder(camera, isIncluded: true);
      expect(back, const LibraryOptions());
    });

    test('are remembered, and damaged ones are refused', () {
      final options = const LibraryOptions().withCameraFolder(other, isIncluded: true).withVideos(shown: false);
      expect(LibraryOptions.decode(options.encode()), options);
      for (final text in ['', '[]', '{"version":2}', '{"version":1,"showVideos":"no"}']) {
        expect(() => LibraryOptions.decode(text), throwsFormatException, reason: text);
      }
    });
  });
}
