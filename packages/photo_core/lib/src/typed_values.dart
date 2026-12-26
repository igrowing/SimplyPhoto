import 'package:photo_core/src/metadata/photo_metadata.dart';

final _typedDate = RegExp(r'^\d{4}-\d\d-\d\d( \d\d:\d\d(:\d\d)?)?$');

/// Reads a date typed as `yyyy-MM-dd HH:mm:ss`; seconds or the whole time may be left out. `null` for anything else.
DateTime? parseTypedDate(String text) {
  final typed = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  return _typedDate.hasMatch(typed) ? parsePhotoDate(typed) : null;
}

/// Reads degrees typed as `41.5`, `-41.5`, `41.5 S` or `S 41.5` (15.1). `null` for anything else.
double? parseDegrees(String text, {required bool isLatitude}) {
  var typed = text.trim().toUpperCase().replaceAll('°', '').replaceAll('−', '-').replaceAll(',', '.');
  final (positive, negative, limit) = isLatitude ? ('N', 'S', 90) : ('E', 'W', 180);
  String? letter;
  for (final candidate in [positive, negative]) {
    if (typed.endsWith(candidate)) {
      typed = typed.substring(0, typed.length - 1);
    } else if (typed.startsWith(candidate)) {
      typed = typed.substring(1);
    } else {
      continue;
    }
    letter = candidate;
    break;
  }
  if (!RegExp(r'^-?\d{1,3}(\.\d+)?$').hasMatch(typed.trim())) return null;
  final value = double.parse(typed.trim());
  // A minus and a letter together have no clear meaning.
  if (value.abs() > limit || letter != null && value < 0) return null;
  return letter == negative ? -value : value;
}

/// Splits a position pasted into one field, such as `41.5, 2.1` or `41.5 N 2.1 E`. `null` if it is only one value, such
/// as `41,5`.
(String, String)? splitPosition(String text) {
  final match = RegExp(
    r'^\s*([NS]?\s*-?\d+(?:\.\d+)?\s*°?\s*[NS]?)(?:\s*;\s*|\s*,\s+|\s+|(?<=\.\d+),)([EW]?\s*-?\d+(?:\.\d+)?\s*°?\s*[EW]?)\s*$',
    caseSensitive: false,
  ).firstMatch(text);
  final (first, second) = (match?[1]?.trim(), match?[2]?.trim());
  return first == null || second == null ? null : (first, second);
}
