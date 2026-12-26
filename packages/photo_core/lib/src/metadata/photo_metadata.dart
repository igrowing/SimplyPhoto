/// Metadata read from a photo. What the photo does not say is `null`, never a default (`PRD-4`).
class PhotoMetadata {
  /// Creates metadata. Latitude and longitude come together or not at all.
  const PhotoMetadata({
    this.title,
    this.description,
    this.taken,
    this.latitude,
    this.longitude,
    this.rating,
    this.tags,
  });

  /// Title.
  final String? title;

  /// Description.
  final String? description;

  /// The original date, as the camera's clock showed it. A UTC [DateTime], as the photo names no time zone.
  final DateTime? taken;

  /// Degrees, north is positive.
  final double? latitude;

  /// Degrees, east is positive.
  final double? longitude;

  /// Stars, 0 to 5.
  final int? rating;

  /// Keywords. `null` if the photo has no field for them, which is not the same as none.
  final List<String>? tags;

  /// This metadata, with what is missing taken from [other].
  PhotoMetadata orElse(PhotoMetadata other) => PhotoMetadata(
    title: title ?? other.title,
    description: description ?? other.description,
    taken: taken ?? other.taken,
    latitude: latitude ?? other.latitude,
    longitude: latitude == null ? other.longitude : longitude,
    rating: rating ?? other.rating,
    tags: tags ?? other.tags,
  );
}

/// The position ([latitude], [longitude]), or `null` if it is none (`LIB-13`).
(double, double)? validPosition(double? latitude, double? longitude) {
  if (latitude == null || longitude == null || !latitude.isFinite || !longitude.isFinite) return null;
  if (latitude == 0 && longitude == 0 || latitude.abs() > 90 || longitude.abs() > 180) return null;
  return (latitude, longitude);
}

final _date = RegExp(r'^(\d{4})[:-](\d\d)[:-](\d\d)(?:[ T](\d\d):(\d\d)(?::(\d\d))?.*)?$');

/// Reads a date of EXIF (`2024:05:17 12:30:00`) or XMP (ISO 8601). `null` if it is not a real date.
DateTime? parsePhotoDate(String text) {
  final match = _date.firstMatch(text.replaceAll('\u0000', '').trim());
  if (match == null) return null;
  final [year, month, day, hour, minute, second] = [for (var i = 1; i <= 6; i++) int.parse(match[i] ?? '0')];
  final date = DateTime.utc(year, month, day, hour, minute, second);
  final isReal = year > 0 && date.month == month && date.day == day && hour < 24 && minute < 60 && second < 60;
  return isReal ? date : null;
}
