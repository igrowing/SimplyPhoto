/// Formats [day] as `yyyy-MM-dd`.
String formatDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// Formats a file size in steps of 1024 with at most one decimal (`DET-7`).
String formatFileSize(int bytes) {
  if (bytes < 0) throw ArgumentError.value(bytes, 'bytes', 'must not be negative');
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (unit < units.length - 1 && (unit == 0 ? value : (value * 10).round() / 10) >= 1024) {
    value /= 1024;
    unit++;
  }
  final text = value.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text} ${units[unit]}';
}

/// Formats a length as `m:ss` or `h:mm:ss` (`DET-7`).
String formatDuration(Duration length) {
  final seconds = (length.inSeconds % 60).toString().padLeft(2, '0');
  final minutes = length.inMinutes % 60;
  return length.inHours > 0 ? '${length.inHours}:${minutes.toString().padLeft(2, '0')}:$seconds' : '$minutes:$seconds';
}

/// Formats a date with its time as `yyyy-MM-dd HH:mm:ss`.
String formatDayAndTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${formatDay(time)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

String _short(double value, int decimals) {
  final text = value.toStringAsFixed(decimals);
  return text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
}

/// Formats an exposure time, `1/250 s` under one second, otherwise `2.5 s` (`DET-7`).
String formatShutter(double seconds) {
  if (!seconds.isFinite || seconds <= 0) throw ArgumentError.value(seconds, 'seconds', 'must be positive');
  if (seconds >= 1) return '${_short(seconds, 1)} s';
  final part = 1 / seconds;
  // Between a half and one second no whole fraction is near.
  return part < 1.9 ? '${_short(seconds, 1)} s' : '1/${part.round()} s';
}

/// Formats an exposure compensation with its sign, `+0.7 EV` (`DET-7`).
String formatCompensation(double value) {
  final text = _short(value.abs(), 1);
  return text == '0' ? '0 EV' : '${value < 0 ? '−' : '+'}$text EV';
}

/// Formats an aperture as `f/1.8`.
String formatAperture(double value) => 'f/${_short(value, 1)}';

/// Formats a focal length as `5.4 mm`, or as `5.4 mm (27 mm)` with its equivalent on 35 mm film (`DET-7`).
String formatFocalLength(double millimetres, {int? equivalent35mm}) =>
    '${_short(millimetres, 1)} mm${equivalent35mm == null ? '' : ' ($equivalent35mm mm)'}';

/// Formats a bitrate in kbit/s or Mbit/s (`DET-7`).
String formatBitrate(int bitsPerSecond) => bitsPerSecond >= 1000000
    ? '${_short(bitsPerSecond / 1000000, 1)} Mbit/s'
    : '${_short(bitsPerSecond / 1000, 0)} kbit/s';

/// Formats a frame rate as `29.97 fps`.
String formatFrameRate(double perSecond) => '${_short(perSecond, 2)} fps';

/// Formats a position with 6 decimals (`requirements.md`, 11).
String formatPosition(double latitude, double longitude) =>
    '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';
