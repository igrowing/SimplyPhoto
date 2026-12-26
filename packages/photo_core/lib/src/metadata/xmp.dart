import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:xml/xml.dart';

const _exif = 'http://ns.adobe.com/exif/1.0/';
const _photoshop = 'http://ns.adobe.com/photoshop/1.0/';
const _xmp = 'http://ns.adobe.com/xap/1.0/';
const _rdf = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#';

/// Reads the XMP packet [text] (`requirements.md`, 26.2).
///
/// Throws a [FormatException] if it is damaged.
PhotoMetadata readXmp(String text) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(text.replaceAll('\u0000', '').trim());
  } on XmlException catch (e) {
    throw FormatException('XMP is damaged: ${e.message}');
  }
  final descriptions = document.descendantElements
      .where((e) => e.name.local == 'Description' && e.name.namespaceUri == _rdf)
      .toList();

  String? value(String namespace, String name) {
    for (final description in descriptions) {
      final found =
          description.getAttribute(name, namespaceUri: namespace) ??
          description.getElement(name, namespaceUri: namespace)?.innerText;
      if (found != null && found.trim().isNotEmpty) return found.trim();
    }
    return null;
  }

  DateTime? date(String namespace, String name) => switch (value(namespace, name)) {
    final String text => parsePhotoDate(text),
    null => null,
  };

  final position = validPosition(
    _degrees(value(_exif, 'GPSLatitude'), 'NS'),
    _degrees(value(_exif, 'GPSLongitude'), 'EW'),
  );
  final rating = double.tryParse(value(_xmp, 'Rating') ?? '')?.toInt();
  return PhotoMetadata(
    taken: date(_exif, 'DateTimeOriginal') ?? date(_photoshop, 'DateCreated') ?? date(_xmp, 'CreateDate'),
    latitude: position?.$1,
    longitude: position?.$2,
    rating: rating != null && rating >= 0 && rating <= 5 ? rating : null,
  );
}

/// Reads `41,24.5N` or `41,24,30N`. [directions] holds the positive letter, then the negative one.
double? _degrees(String? text, String directions) {
  if (text == null || text.length < 2) return null;
  final direction = directions.indexOf(text[text.length - 1].toUpperCase());
  final parts = text.substring(0, text.length - 1).split(',').map(double.tryParse).toList();
  if (direction < 0 || parts.length > 3) return null;
  var sum = 0.0;
  for (final (i, part) in parts.indexed) {
    if (part == null) return null;
    sum += part / const [1, 60, 3600][i];
  }
  return direction == 1 ? -sum : sum;
}
