import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

import 'photo_files.dart';

Uint8List _n32(int value, [Endian endian = Endian.big]) =>
    Uint8List(4)..buffer.asByteData().setUint32(0, value, endian);

List<int> _box(String type, List<int> content) => [..._n32(content.length + 8), ...latin1.encode(type), ...content];

final List<int> _mp4 = [
  ..._box('ftyp', latin1.encode('isom0000')),
  ..._box('mdat', List.filled(90, 7)),
  ..._box('moov', List.filled(30, 1)),
];

const _google =
    'xmlns:Camera="http://ns.google.com/photos/1.0/camera/" '
    'xmlns:Container="http://ns.google.com/photos/1.0/container/" '
    'xmlns:Item="http://ns.google.com/photos/1.0/container/item/"';

String _directory(List<(String semantic, int length)> items) =>
    '<Container:Directory><rdf:Seq>${[for (final (semantic, length) in items) '<rdf:li rdf:parseType="Resource"><Container:Item Item:Mime="x/y" Item:Semantic="$semantic" Item:Length="$length"/></rdf:li>'].join()}</rdf:Seq></Container:Directory>';

String _motionXmp({int? length, String said = '1'}) => xmp(
  '$_google Camera:MotionPhoto="$said" Camera:MotionPhotoVersion="1"',
  _directory([('Primary', 0), ('MotionPhoto', length ?? _mp4.length)]),
);

/// The end of a Samsung file: named blocks, then a list that tells how far each lies before it.
List<int> _samsungTrailer(List<int> clip) {
  List<int> block(int type, String name, List<int> data) => [
    0,
    0,
    type & 0xFF,
    type >> 8,
    ..._n32(name.length, Endian.little),
    ...latin1.encode(name),
    ...data,
  ];
  final blocks = [
    (0x0A01, block(0x0A01, 'Image_UTC_Data', latin1.encode('1700000000000'))),
    (0x0A30, block(0x0A30, 'MotionPhoto_Data', clip)),
  ];
  var left = blocks.fold(0, (sum, block) => sum + block.$2.length);
  final list = <int>[...latin1.encode('SEFH'), ..._n32(107, Endian.little), ..._n32(blocks.length, Endian.little)];
  for (final (type, data) in blocks) {
    list.addAll([0, 0, type & 0xFF, type >> 8, ..._n32(left, Endian.little), ..._n32(data.length, Endian.little)]);
    left -= data.length;
  }
  return [
    for (final (_, data) in blocks) ...data,
    ...list,
    ..._n32(list.length, Endian.little),
    ...latin1.encode('SEFT'),
  ];
}

/// The end of a Huawei or Honor file: 40 bytes of text. The number counts from the clip to them, or in older files
/// perhaps to the end.
List<int> _huaweiTrailer(int length) => latin1.encode('${'v6_f33'.padRight(20)}${'LIVE_$length'.padRight(20)}');

void main() {
  MotionClip? find(List<int> file) => findMotionClip(MemoryByteSource(Uint8List.fromList(file)));

  List<int> contentOf(List<int> file) {
    final clip = find(file);
    if (clip == null) fail('no clip');
    return file.sublist(clip.offset, clip.offset + clip.length);
  }

  test('VIE-35 the clip of a Google photo is found', () {
    expect(contentOf([...jpeg(xmp: _motionXmp()), ..._mp4]), _mp4);
  });

  test('VIE-35 the clip is found behind the brightness map of an Ultra HDR photo', () {
    final text = xmp(
      '$_google Camera:MotionPhoto="1"',
      _directory([('Primary', 0), ('GainMap', 25), ('MotionPhoto', _mp4.length)]),
    );
    expect(contentOf([...jpeg(xmp: text), ...List.filled(25, 9), ..._mp4]), _mp4);
  });

  test('VIE-35 items written as elements are read too', () {
    final text = xmp(
      _google,
      '<Camera:MotionPhoto>1</Camera:MotionPhoto><Container:Directory><rdf:Seq><rdf:li rdf:parseType="Resource">'
      '<Container:Item rdf:parseType="Resource"><Item:Semantic>MotionPhoto</Item:Semantic>'
      '<Item:Length>${_mp4.length}</Item:Length></Container:Item></rdf:li></rdf:Seq></Container:Directory>',
    );
    expect(contentOf([...jpeg(xmp: text), ..._mp4]), _mp4);
  });

  test('VIE-35 the clip of an older phone is found', () {
    final text = xmp('$_google Camera:MicroVideo="1" Camera:MicroVideoOffset="${_mp4.length}"');
    expect(contentOf([...jpeg(xmp: text), ..._mp4]), _mp4);
  });

  test('VIE-35 the clip of a Samsung photo is found, without XMP and with a wrong length in it', () {
    expect(contentOf([...jpeg(), ..._samsungTrailer(_mp4)]), _mp4);
    expect(contentOf([...jpeg(xmp: _motionXmp(length: 77)), ..._samsungTrailer(_mp4)]), _mp4);
  });

  test('VIE-35 the clip of a Huawei photo is found, which has no XMP', () {
    expect(contentOf([...jpeg(), ..._mp4, ..._huaweiTrailer(_mp4.length)]), _mp4);
    expect(contentOf([...jpeg(), ..._mp4, ..._huaweiTrailer(_mp4.length + 40)]), _mp4);
  });

  test('VIE-35 a Huawei trailer without its clip counts for nothing', () {
    expect(find([...jpeg(), ..._huaweiTrailer(500)]), isNull);
    expect(find([...jpeg(), ..._huaweiTrailer(1 << 40)]), isNull);
    expect(find([...jpeg(), ...List.filled(200, 5), ..._huaweiTrailer(200)]), isNull);
    expect(find([...jpeg(), ...latin1.encode('LIVE_')]), isNull);
  });

  test('VIE-35 the clip of a HEIC photo is found', () {
    final photo = [..._box('ftyp', latin1.encode('heic0000')), ..._box('meta', List.filled(20, 0))];
    expect(contentOf([...photo, ..._box('mpvd', _mp4)]), _mp4);
    expect(contentOf([...photo, ..._box('mpvd', _mp4), ..._box('sefd', List.filled(9, 0))]), _mp4);
    expect(find(photo), isNull);
  });

  test('VIE-35 a photo that names a clip it does not hold is an ordinary one', () {
    expect(find(jpeg(xmp: _motionXmp())), isNull);
    expect(find(jpeg(xmp: _motionXmp(length: 1 << 40))), isNull);
    expect(find([...jpeg(xmp: _motionXmp()), ...List.filled(_mp4.length, 5)]), isNull);
    final cut = _mp4.sublist(0, 60);
    expect(
      find([...jpeg(xmp: _motionXmp(length: cut.length)), ...cut]),
      isNull,
      reason: 'only its beginning',
    );
    expect(find([...jpeg(), ..._samsungTrailer(List.filled(50, 3))]), isNull);
    expect(
      find([...jpeg(xmp: _motionXmp(said: '0')), ..._mp4]),
      isNull,
      reason: 'switched off',
    );
  });

  test('VIE-35 other and damaged files have no clip', () {
    expect(find(jpeg()), isNull);
    expect(find(const [1, 2, 3]), isNull);
    expect(find(png('IDAT', const [1])), isNull);
    expect(find([...jpeg(), ...latin1.encode('SEFT')]), isNull);
    expect(find([...jpeg(), ..._n32(0xFFFFFFFF), ...latin1.encode('SEFT')]), isNull);
    expect(contentOf([...jpeg(xmp: '<x:xmpmeta MotionPhoto'), ..._samsungTrailer(_mp4)]), _mp4);
  });

  test('VIE-35 the clip is still there after the metadata was edited', () {
    const change = MetadataChange(title: TextChange('A much longer title than before'), addedTags: ['one', 'two']);
    for (final file in [
      [...jpeg(xmp: _motionXmp()), ..._mp4],
      [...jpeg(exif: exif(rating: 1), xmp: _motionXmp()), ..._samsungTrailer(_mp4)],
      [...jpeg(), ..._samsungTrailer(_mp4)],
      [...jpeg(), ..._mp4, ..._huaweiTrailer(_mp4.length)],
    ]) {
      final parts = rewriteMetadata(
        MemoryByteSource(Uint8List.fromList(file)),
        change,
        known: const PhotoMetadata(),
      )?.parts;
      if (parts == null) fail('not written');
      final written = [
        for (final part in parts)
          ...switch (part) {
            NewPart(:final bytes) => bytes,
            OldPart(:final offset, :final length) => file.sublist(offset, offset + length),
          },
      ];
      expect(readMetadata(MemoryByteSource(Uint8List.fromList(written)))?.tags, ['one', 'two']);
      expect(contentOf(written), _mp4);
    }
  });
}
