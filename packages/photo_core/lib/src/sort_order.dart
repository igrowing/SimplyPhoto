/// What photos are sorted by (`GAL-27`), in the order offered.
enum SortField {
  /// Date taken.
  date,

  /// Full path.
  name,

  /// Position from south to north.
  place,

  /// Stars, then date.
  rating,

  /// Modification date of the file.
  modified,

  /// The larger of width and height.
  width,

  /// File size.
  size,
}

/// A sort order: one field and a direction.
class SortOrder {
  /// Creates an order.
  const SortOrder(this.field, {required this.descending});

  /// Reads what [encode] wrote. Throws a [FormatException] for anything else.
  factory SortOrder.decode(String text) {
    final [name, direction, ...rest] = text.split(' ').length < 2 ? ['', ''] : text.split(' ');
    final field = SortField.values.asNameMap()[name];
    if (field == null || rest.isNotEmpty || (direction != 'asc' && direction != 'desc')) {
      throw FormatException('Not a sort order', text);
    }
    return SortOrder(field, descending: direction == 'desc');
  }

  /// Date taken, newest first (`GAL-27`).
  static const initial = SortOrder(SortField.date, descending: true);

  /// What is sorted by.
  final SortField field;

  /// Whether the largest value comes first.
  final bool descending;

  /// The order after the user chose [chosen]: the current one is reversed, another starts ascending (`GAL-28`).
  SortOrder choose(SortField chosen) => SortOrder(chosen, descending: chosen == field && !descending);

  /// Text form for the settings.
  String encode() => '${field.name} ${descending ? 'desc' : 'asc'}';

  @override
  bool operator ==(Object other) => other is SortOrder && other.field == field && other.descending == descending;

  @override
  int get hashCode => Object.hash(field, descending);
}

/// The value a photo is sorted by, for the label of the fast scroller (`GAL-16`).
sealed class SortValue {
  const SortValue();
}

/// A day.
final class DayValue extends SortValue {
  /// Creates the value.
  const DayValue(this.day);

  /// Wall clock time where the photo was taken, or local time of a file date.
  final DateTime day;
}

/// Folder and file name.
final class NameValue extends SortValue {
  /// Creates the value.
  const NameValue(this.name);

  /// Such as `Rome/IMG_1.jpg`.
  final String name;
}

/// A position.
final class PlaceValue extends SortValue {
  /// Creates the value.
  const PlaceValue(this.latitude, this.longitude, {this.name});

  /// Degrees, north is positive.
  final double latitude;

  /// Degrees, east is positive.
  final double longitude;

  /// The known name of the place, the most precise part first (`GAL-17`).
  final String? name;
}

/// Stars.
final class RatingValue extends SortValue {
  /// Creates the value.
  const RatingValue(this.stars);

  /// 0 to 5.
  final int stars;
}

/// Width in pixels.
final class WidthValue extends SortValue {
  /// Creates the value.
  const WidthValue(this.pixels);

  /// The larger of width and height.
  final int pixels;
}

/// File size.
final class SizeValue extends SortValue {
  /// Creates the value.
  const SizeValue(this.bytes);

  /// Size in bytes.
  final int bytes;
}
