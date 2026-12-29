import 'dart:math' as math;

/// The speeds the user can choose for a video, the usual one first (`VID-9`).
const List<double> videoSpeeds = [1, 1.5, 2, 3];

/// A video that was stopped so close to its end counts as ended (`VID-13`).
const Duration videoEnding = Duration(seconds: 3);

/// The speed after [speed]. After the last one comes the first (`VID-9`).
double nextVideoSpeed(double speed) => videoSpeeds[(videoSpeeds.indexOf(speed) + 1) % videoSpeeds.length];

/// The speed while a finger holds on a video that plays at [speed]: twice as fast, but not above the highest (`VID-10`).
double heldVideoSpeed(double speed) => math.min(speed * 2, videoSpeeds.last);

/// Writes [speed] as on the button, such as `1.5x`. It looks the same in every language.
String formatSpeed(double speed) => '${speed == speed.roundToDouble() ? speed.round() : speed}x';

/// Where a video of [length] goes on that was stopped at [position], `null` for its beginning (`VID-13`).
Duration? placeToResume(Duration position, {required Duration length}) =>
    position > Duration.zero && position < length - videoEnding ? position : null;
