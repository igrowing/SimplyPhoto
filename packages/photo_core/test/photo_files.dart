import 'dart:convert';
import 'dart:typed_data';

/// Builds an EXIF block with the given values.
Uint8List exif({
  String? original,
  String? changed,
  int? rating,
  List<int>? latitude,
  String south = 'N',
  Endian endian = Endian.little,
}) {
  final data = BytesBuilder();
  Uint8List n16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v, endian);
  Uint8List n32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, endian);
  void entry(int tag, int type, int count, List<int> value) {
    data
      ..add(n16(tag))
      ..add(n16(type))
      ..add(n32(count))
      ..add([...value, 0, 0, 0, 0].sublist(0, 4));
  }

  const main = 8, sub = 100, gps = 150, text = 250, position = 300;
  data
    ..add(latin1.encode(endian == Endian.little ? 'II' : 'MM'))
    ..add(n16(42))
    ..add(n32(main))
    ..add(n16(4));
  entry(0x0132, 2, changed == null ? 1 : 20, changed == null ? [0] : n32(text + 20));
  entry(0x4746, 3, rating == null ? 0 : 1, n16(rating ?? 0));
  entry(0x8769, 4, 1, n32(sub));
  entry(0x8825, 4, 1, n32(gps));
  data.add(Uint8List(sub - data.length));
  data.add(n16(original == null ? 0 : 1));
  if (original != null) entry(0x9003, 2, 20, n32(text));
  data.add(Uint8List(gps - data.length));
  data.add(n16(latitude == null ? 0 : 4));
  if (latitude != null) {
    entry(1, 2, 2, latin1.encode(south));
    entry(2, 5, 3, n32(position));
    entry(3, 2, 2, latin1.encode('E'));
    entry(4, 5, 3, n32(position));
  }
  data
    ..add(Uint8List(text - data.length))
    ..add(latin1.encode((original ?? '').padRight(20, '\u0000')))
    ..add(latin1.encode((changed ?? '').padRight(20, '\u0000')))
    ..add(Uint8List(position - text - 40));
  for (final part in latitude ?? [0, 0, 0]) {
    data
      ..add(n32(part))
      ..add(n32(1));
  }
  return data.toBytes();
}

String xmp(String attributes, [String content = '']) =>
    '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
    '<rdf:Description xmlns:exif="http://ns.adobe.com/exif/1.0/" xmlns:xmp="http://ns.adobe.com/xap/1.0/" '
    'xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/" $attributes>$content</rdf:Description></rdf:RDF></x:xmpmeta>';

Uint8List jpeg({Uint8List? exif, String? xmp}) {
  List<int> segment(List<int> data) => [0xFF, 0xE1, (data.length + 2) >> 8, (data.length + 2) & 0xFF, ...data];
  return Uint8List.fromList([
    ...[0xFF, 0xD8],
    if (exif != null) ...segment([...latin1.encode('Exif\u0000\u0000'), ...exif]),
    if (xmp != null) ...segment([...latin1.encode('http://ns.adobe.com/xap/1.0/\u0000'), ...utf8.encode(xmp)]),
    ...[0xFF, 0xDA, 0, 2, 0, 0, 0, 0, 0xFF, 0xD9],
  ]);
}

Uint8List png(String type, List<int> data, [List<(String, List<int>)> more = const []]) {
  final bytes = BytesBuilder()..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  for (final (type, data) in [(type, data), ...more, ('IEND', const <int>[])]) {
    bytes
      ..add(Uint8List(4)..buffer.asByteData().setUint32(0, data.length))
      ..add(latin1.encode(type))
      ..add(data)
      ..add([0, 0, 0, 0]);
  }
  return bytes.toBytes();
}

Uint8List webp(String type, List<int> data) {
  Uint8List n32(int value) => Uint8List(4)..buffer.asByteData().setUint32(0, value, Endian.little);
  return Uint8List.fromList([
    ...latin1.encode('RIFF'),
    ...n32(12 + data.length + data.length % 2),
    ...latin1.encode('WEBP$type'),
    ...[...n32(data.length), ...data, if (data.length.isOdd) 0],
  ]);
}
