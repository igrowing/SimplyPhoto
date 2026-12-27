import 'package:photo_core/src/map/map_camera.dart';

/// Longest name of a place that is taken from a link.
const _longestName = 200;

/// What a `geo:` link points to (`MAP-27`).
sealed class GeoLink {
  const GeoLink();

  /// Reads a link such as `geo:43.3,11.3?z=12` or `geo:0,0?q=43.3,11.3(Siena)`. `null` if it is none, or if its numbers
  /// are not a position.
  static GeoLink? parse(String link) {
    final match = _link.firstMatch(link.trim());
    if (match == null) return null;
    final values = <String, String>{};
    try {
      for (final part in (match[2] ?? '').split('&')) {
        final at = part.indexOf('=');
        if (at > 0) values[part.substring(0, at).toLowerCase()] = Uri.decodeQueryComponent(part.substring(at + 1));
      }
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
    final zoom = switch (double.tryParse(values['z'] ?? '')) {
      final zoom? when zoom.isFinite => zoom.clamp(mapZoomRange.$1, mapZoomRange.$2),
      _ => null,
    };
    // The height and the parameters after `;` say nothing about the place on the map.
    final numbers = (match[1] ?? '').split(';').first;
    final query = (values['q'] ?? '').trim();
    if (query.isNotEmpty) {
      final named = _namedPosition.firstMatch(query);
      if (_position(named?[1], zoom, name: named?[2]) case final position?) return position;
      final text = query.length > _longestName ? query.substring(0, _longestName) : query;
      // With both, such as "geo:43.3,11.3?q=Siena", the numbers say where the name is meant.
      final near = _position(numbers, zoom, name: text);
      return near == null || near.latitude == 0 && near.longitude == 0 ? GeoSearch(text) : near;
    }
    return _position(numbers, zoom);
  }

  static final _link = RegExp(r'^geo:([^?]*)(?:\?(.*))?$', caseSensitive: false, dotAll: true);
  static final _namedPosition = RegExp(r'^([^(]+?)\s*(?:\((.*)\))?$', dotAll: true);
  static final _number = RegExp(r'^[-+]?\d{1,3}(?:\.\d+)?$');

  static GeoPosition? _position(String? text, double? zoom, {String? name}) {
    final parts = (text ?? '').split(',').map((part) => part.trim()).toList();
    if (parts.length < 2 || parts.length > 3 || !parts.take(2).every(_number.hasMatch)) return null;
    final (latitude, longitude) = (double.parse(parts[0]), double.parse(parts[1]));
    if (latitude.abs() > 90 || longitude.abs() > 180) return null;
    final label = name?.trim() ?? '';
    return GeoPosition(
      latitude,
      longitude,
      zoom: zoom,
      name: label.isEmpty ? null : (label.length > _longestName ? label.substring(0, _longestName) : label),
    );
  }
}

/// A position, perhaps with its name.
final class GeoPosition extends GeoLink {
  /// Creates the position.
  const GeoPosition(this.latitude, this.longitude, {this.zoom, this.name});

  /// Degrees, north is positive.
  final double latitude;

  /// Degrees, east is positive.
  final double longitude;

  /// How near the map is shown.
  final double? zoom;

  /// What is there.
  final String? name;

  /// The link to this position, without its name (`GAL-34`).
  String get link {
    final zoom = this.zoom;
    return 'geo:${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}'
        '${zoom == null ? '' : '?z=${zoom.round()}'}';
  }
}

/// The name of a place without its position.
final class GeoSearch extends GeoLink {
  /// Creates the link.
  const GeoSearch(this.text);

  /// What to look for.
  final String text;
}
