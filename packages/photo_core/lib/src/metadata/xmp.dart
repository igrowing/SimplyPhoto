import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:photo_core/src/tags.dart';
import 'package:xml/xml.dart';

const _dc = 'http://purl.org/dc/elements/1.1/';
const _exif = 'http://ns.adobe.com/exif/1.0/';
const _photoshop = 'http://ns.adobe.com/photoshop/1.0/';
const _xmp = 'http://ns.adobe.com/xap/1.0/';
const _camera = 'http://ns.google.com/photos/1.0/camera/';
const _container = 'http://ns.google.com/photos/1.0/container/';
const _item = 'http://ns.google.com/photos/1.0/container/item/';
const _rdf = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#';

/// Reads the XMP packet [text] (`requirements.md`, 26.2).
///
/// Throws a [FormatException] if it is damaged.
PhotoMetadata readXmp(String text) => XmpPacket.parse(text).metadata;

/// An XMP packet that can be read and changed. What the app does not know in it stays (`EDT-15`).
class XmpPacket {
  XmpPacket._(this._document);

  /// A packet that says nothing.
  factory XmpPacket.empty() => XmpPacket.parse(
    '<?xpacket begin="\uFEFF" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
    '<x:xmpmeta xmlns:x="adobe:ns:meta/">\n'
    ' <rdf:RDF xmlns:rdf="$_rdf">\n'
    '  <rdf:Description rdf:about=""/>\n'
    ' </rdf:RDF>\n'
    '</x:xmpmeta>\n'
    '<?xpacket end="w"?>',
  );

  /// Reads [text]. Throws a [FormatException] if it is damaged.
  factory XmpPacket.parse(String text) {
    try {
      return XmpPacket._(XmlDocument.parse(text.replaceAll('\u0000', '').trim()));
    } on XmlException catch (e) {
      throw FormatException('XMP is damaged: ${e.message}');
    }
  }

  final XmlDocument _document;

  /// Descriptions inside a property describe that property, not the photo.
  late final List<XmlElement> _descriptions = _document.descendantElements
      .where((e) => _isRdf(e, 'Description') && (e.parentElement == null || _isRdf(e.parentElement, 'RDF')))
      .toList();

  static bool _isRdf(XmlElement? element, String name) =>
      element != null && element.name.local == name && element.name.namespaceUri == _rdf;

  /// Where new properties go.
  XmlElement get _first {
    if (_descriptions.firstOrNull case final first?) return first;
    final root = _document.descendantElements.where((e) => _isRdf(e, 'RDF')).firstOrNull;
    if (root == null) throw const FormatException('XMP has no content');
    final prefix = root.name.prefix ?? 'rdf';
    final added = XmlElement(XmlName.parts('Description', prefix: prefix, namespaceUri: _rdf), [
      XmlAttribute(XmlName.parts('about', prefix: prefix, namespaceUri: _rdf), ''),
    ]);
    root
      ..isSelfClosing = false
      ..children.add(added);
    _descriptions.add(added);
    return added;
  }

  /// What the packet says.
  PhotoMetadata get metadata {
    final position = validPosition(
      _degrees(_value(_exif, 'GPSLatitude'), 'NS'),
      _degrees(_value(_exif, 'GPSLongitude'), 'EW'),
    );
    final rating = double.tryParse(_value(_xmp, 'Rating') ?? '')?.toInt();
    return PhotoMetadata(
      title: _text(_dc, 'title'),
      description: _text(_dc, 'description'),
      taken: _date(_exif, 'DateTimeOriginal') ?? _date(_photoshop, 'DateCreated') ?? _date(_xmp, 'CreateDate'),
      latitude: position?.$1,
      longitude: position?.$2,
      rating: rating != null && rating >= 0 && rating <= 5 ? rating : null,
      tags: _tags,
    );
  }

  /// What the packet says about a clip in the file: whether there is one, `null` if it does not say, and how far before
  /// the end of the file it may begin.
  ({bool? isMotion, List<int> distances}) get motion {
    final said = _value(_camera, 'MotionPhoto');
    final distances = <int>[];
    var isClip = false;
    var distance = 0;
    // The items lie in the file in this order, and the first one is the photo itself.
    for (final item in _document.descendantElements.where(
      (e) => e.name.local == 'Item' && e.name.namespaceUri == _container,
    )) {
      String? value(String name) =>
          item.getAttribute(name, namespaceUri: _item) ??
          item.descendantElements
              .where((e) => e.name.local == name && e.name.namespaceUri == _item)
              .firstOrNull
              ?.innerText;
      isClip = isClip || value('Semantic')?.trim() == 'MotionPhoto';
      if (isClip) distance += int.tryParse(value('Length')?.trim() ?? '') ?? 0;
    }
    if (distance > 0) distances.add(distance);
    // Before there was a common format.
    final old = int.tryParse(_value(_camera, 'MicroVideoOffset') ?? '') ?? 0;
    if (old > 0) distances.add(old);
    return (isMotion: said == null ? null : said == '1', distances: distances);
  }

  String? _value(String namespace, String name) {
    for (final description in _descriptions) {
      final found =
          description.getAttribute(name, namespaceUri: namespace) ??
          description.getElement(name, namespaceUri: namespace)?.innerText;
      if (found != null && found.trim().isNotEmpty) return found.trim();
    }
    return null;
  }

  DateTime? _date(String namespace, String name) => switch (_value(namespace, name)) {
    final String text => parsePhotoDate(text),
    null => null,
  };

  Iterable<XmlElement> _elements(String namespace, String name) => [
    for (final description in _descriptions) ?description.getElement(name, namespaceUri: namespace),
  ];

  static List<XmlElement> _items(XmlElement property) =>
      property.descendantElements.where((e) => e.name.local == 'li' && e.name.namespaceUri == _rdf).toList();

  static XmlElement? _defaultItem(List<XmlElement> items) =>
      items.where((item) => item.getAttribute('xml:lang')?.toLowerCase() == 'x-default').firstOrNull;

  /// A text that may be there in several languages. The one marked as default counts, otherwise the first.
  String? _text(String namespace, String name) {
    for (final property in _elements(namespace, name)) {
      final items = _items(property);
      final item = _defaultItem(items) ?? items.firstOrNull;
      final text = (item ?? property).innerText.trim();
      if (text.isNotEmpty) return text;
    }
    return _value(namespace, name);
  }

  List<String>? get _tags {
    final lists = _elements(_dc, 'subject');
    if (lists.isEmpty) {
      final single = _value(_dc, 'subject');
      return single == null ? null : distinctTags([single]);
    }
    return distinctTags([
      for (final list in lists)
        if (_items(list) case final items when items.isNotEmpty)
          for (final item in items) item.innerText
        else
          list.innerText,
    ]);
  }

  // Changing

  /// Sets the title, or removes it in all languages.
  set title(String? text) => _setText('title', text);

  /// Sets the description, or removes it in all languages.
  set description(String? text) => _setText('description', text);

  /// Sets the tags.
  set tags(List<String> tags) {
    final place = _remove(_dc, 'subject');
    if (tags.isEmpty) return;
    _add(place, _dc, 'dc', 'subject', [
      _rdfElement(
        place,
        'Bag',
        children: [
          for (final tag in tags) _rdfElement(place, 'li', children: [XmlText(tag)]),
        ],
      ),
    ]);
  }

  /// Sets the stars, or removes them.
  set rating(int? stars) => _setSimple(_xmp, 'xmp', 'Rating', stars == null ? null : '$stars');

  /// Sets the original date if the packet has one, or removes every date that the app would take for it.
  set taken(DateTime? date) {
    for (final (namespace, name) in const [(_exif, 'DateTimeOriginal'), (_photoshop, 'DateCreated')]) {
      final old = _value(namespace, name);
      if (old == null) continue;
      final zone = RegExp(r'(?:Z|[+-]\d\d:\d\d)$').firstMatch(old)?[0] ?? '';
      final text = date?.toIso8601String().substring(0, 19);
      _setSimple(namespace, '', name, text == null ? null : text + (old.contains(':') ? zone : ''));
    }
    if (date == null) _remove(_xmp, 'CreateDate');
  }

  /// Sets the position if the packet has one, or removes it. The height goes with it.
  set position((double, double)? place) {
    if (_value(_exif, 'GPSLatitude') == null && _value(_exif, 'GPSLongitude') == null) return;
    String text(double value, String letters) {
      // A hundred-millionth of a minute, so that nothing is lost.
      final minutes = (value.abs() * 60 * 1e8).round();
      final rest = '${minutes % 6000000000}'.padLeft(9, '0');
      final split = rest.length - 8;
      return '${minutes ~/ 6000000000},${rest.substring(0, split)}.${rest.substring(split)}'
          '${letters[value < 0 ? 1 : 0]}';
    }

    _setSimple(_exif, 'exif', 'GPSLatitude', place == null ? null : text(place.$1, 'NS'));
    _setSimple(_exif, 'exif', 'GPSLongitude', place == null ? null : text(place.$2, 'EW'));
    _remove(_exif, 'GPSAltitude');
    _remove(_exif, 'GPSAltitudeRef');
  }

  /// The changed packet as text.
  String finish() {
    // Blanks around the elements are only room to grow, which is not needed as the file is written anew.
    _document.children.removeWhere((node) => node is XmlText);
    return _document.children.map((node) => node.toXmlString()).join('\n');
  }

  /// Removes a property wherever it is. Returns the description that had it, or the first one.
  XmlElement _remove(String namespace, String name) {
    XmlElement? place;
    for (final description in _descriptions) {
      final attribute = description.getAttributeNode(name, namespaceUri: namespace);
      final element = description.getElement(name, namespaceUri: namespace);
      if (attribute == null && element == null) continue;
      place ??= description;
      if (attribute != null) description.attributes.remove(attribute);
      if (element != null) description.children.remove(element);
    }
    return place ?? _first;
  }

  void _setSimple(String namespace, String prefix, String name, String? value) {
    if (value != null) {
      for (final description in _descriptions) {
        final attribute = description.getAttributeNode(name, namespaceUri: namespace);
        final element = description.getElement(name, namespaceUri: namespace);
        if (attribute != null) {
          attribute.value = value;
          return;
        }
        if (element != null) {
          element.children
            ..clear()
            ..add(XmlText(value));
          return;
        }
      }
    }
    final place = _remove(namespace, name);
    if (value == null) return;
    place.attributes.add(XmlAttribute(_name(place, namespace, prefix, name), value));
  }

  void _setText(String name, String? text) {
    if (text != null) {
      for (final property in _elements(_dc, name)) {
        final items = _items(property);
        final list = items.firstOrNull?.parentElement;
        if (list == null) continue;
        if (_defaultItem(items) case final item?) {
          item.children
            ..clear()
            ..add(XmlText(text));
        } else {
          list.children.insert(0, _languageItem(list, text));
        }
        return;
      }
    }
    final place = _remove(_dc, name);
    if (text == null) return;
    _add(place, _dc, 'dc', name, [
      _rdfElement(place, 'Alt', children: [_languageItem(place, text)]),
    ]);
  }

  static XmlElement _languageItem(XmlElement place, String text) =>
      _rdfElement(place, 'li', children: [XmlText(text)])
        ..attributes.add(XmlAttribute(const XmlName.qualified('xml:lang'), 'x-default'));

  static void _add(XmlElement place, String namespace, String prefix, String name, List<XmlNode> children) {
    place
      ..isSelfClosing = false
      ..children.add(XmlElement(_name(place, namespace, prefix, name), const [], children));
  }

  static XmlElement _rdfElement(XmlElement place, String name, {required List<XmlNode> children}) =>
      XmlElement(_name(place, _rdf, 'rdf', name), const [], children);

  /// The name with the prefix that [place] knows for [namespace]. Declares one there if it knows none.
  static XmlName _name(XmlElement place, String namespace, String wanted, String name) {
    final known = <String, String>{};
    for (final element in [place, ...place.ancestors.whereType<XmlElement>()]) {
      for (final attribute in element.attributes) {
        if (attribute.name.prefix == 'xmlns') known.putIfAbsent(attribute.name.local, () => attribute.value);
      }
    }
    var prefix = known.entries.where((entry) => entry.value == namespace).firstOrNull?.key;
    if (prefix == null) {
      prefix = wanted;
      for (var i = 1; known.containsKey(prefix); i++) {
        prefix = '$wanted$i';
      }
      place.attributes.insert(0, XmlAttribute(XmlName.namespace(name: prefix), namespace));
    }
    return XmlName.parts(name, prefix: prefix, namespaceUri: namespace);
  }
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
