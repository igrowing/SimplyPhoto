import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

import 'photo_files.dart';

PhotoMetadata read(Uint8List file) => readMetadata(MemoryByteSource(file)) ?? fail('Not a photo');

Uint8List join(Uint8List old, List<FilePart> parts) => Uint8List.fromList([
  for (final part in parts)
    ...switch (part) {
      OldPart(:final offset, :final length) => old.sublist(offset, offset + length),
      NewPart(:final bytes) => bytes,
    },
]);

/// Writes [change] and returns the new file, or the same one if nothing was to be written.
Uint8List write(Uint8List file, MetadataChange change, {PhotoMetadata known = const PhotoMetadata()}) {
  final result = rewriteMetadata(MemoryByteSource(file), change, known: known) ?? fail('Not a photo');
  final parts = result.parts;
  final written = parts == null ? file : join(file, parts);
  expect(isWritten(read(written), result.metadata, change), isTrue, reason: '${read(written).tags}');
  return written;
}

/// The EXIF fields of all directories of the first EXIF block, as raw text, and with the content of long values.
Map<String, String> exifFields(Uint8List file) {
  final start = latin1.decode(file).indexOf('Exif\u0000\u0000') + 6;
  final data = ByteData.sublistView(file, start);
  final endian = data.getUint8(0) == 0x49 ? Endian.little : Endian.big;
  final fields = <String, String>{};
  void directory(String name, int at) {
    for (var i = 0, e = at + 2; i < data.getUint16(at, endian); i++, e += 12) {
      final (tag, type) = (data.getUint16(e, endian), data.getUint16(e + 2, endian));
      final count = data.getUint32(e + 4, endian);
      final size = count * const {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 7: 1, 10: 8}[type]!;
      final value = data.getUint32(e + 8, endian);
      if (tag == 0x8769 || tag == 0x8825) {
        directory(tag == 0x8769 ? 'photo' : 'gps', value);
      } else {
        final place = size <= 4 ? e + 8 : value;
        fields['$name ${tag.toRadixString(16)}'] = '$type ${Uint8List.sublistView(data, place, place + size)}';
      }
    }
  }

  directory('main', data.getUint32(4, endian));
  return fields;
}

/// EXIF as a camera writes it: maker, model, software, change date, maker notes, digitized date.
Uint8List cameraExif(Endian endian) {
  final data = ByteData(420);
  void entry(int at, int tag, int type, int count, int value) => data
    ..setUint16(at, tag, endian)
    ..setUint16(at + 2, type, endian)
    ..setUint32(at + 4, count, endian)
    ..setUint32(at + 8, value, endian);
  void text(int at, String value) => data.buffer.asUint8List().setAll(at, latin1.encode('$value\u0000'));
  data
    ..setUint16(0, endian == Endian.little ? 0x4949 : 0x4D4D)
    ..setUint16(2, 42, endian)
    ..setUint32(4, 8, endian)
    ..setUint16(8, 5, endian);
  entry(10, 0x010F, 2, 5, 200);
  entry(22, 0x0110, 2, 8, 206);
  entry(34, 0x0131, 2, 8, 220);
  entry(46, 0x0132, 2, 20, 230);
  entry(58, 0x8769, 4, 1, 80);
  // The next directory is the one of the small preview.
  data
    ..setUint32(70, 170, endian)
    ..setUint16(80, 3, endian);
  entry(82, 0x9003, 2, 20, 250);
  entry(94, 0x9004, 2, 20, 270);
  entry(106, 0x927C, 7, 100, 300);
  data.setUint16(170, 0, endian);
  text(200, 'Acme');
  text(206, 'Model 7');
  text(220, 'Phone 1');
  text(230, '2024:05:18 08:00:00');
  text(250, '2024:05:17 12:30:45');
  text(270, '2024:05:17 12:30:46');
  for (var i = 300; i < 400; i++) {
    data.setUint8(i, i % 251);
  }
  return data.buffer.asUint8List();
}

void main() {
  final date = DateTime.utc(2020, 1, 2, 3, 4, 5);
  final everything = MetadataChange(
    title: const TextChange('Bridge & <river>'),
    description: const TextChange('Über den Fluß — שלום'),
    date: SetDate(date),
    position: (place: (-41.5123456, 2.1623456)),
    rating: (stars: 4),
    addedTags: const ['favorite', 'Söll'],
  );
  void expectEverything(PhotoMetadata found) {
    expect((found.title, found.description), ('Bridge & <river>', 'Über den Fluß — שלום'));
    expect((found.taken, found.rating), (date, 4));
    expect(found.latitude, closeTo(-41.5123456, 1e-7));
    expect(found.longitude, closeTo(2.1623456, 1e-7));
    expect(found.tags, ['favorite', 'Söll']);
  }

  final picture = [0xFF, 0xDA, 0, 2, 0, 0, 0, 0, 0xFF, 0xD9];
  final files = {
    'JPEG without metadata': jpeg(),
    'JPEG of a camera': jpeg(exif: cameraExif(Endian.little)),
    'JPEG of a camera, big-endian': jpeg(exif: cameraExif(Endian.big)),
    'JPEG with XMP': jpeg(exif: cameraExif(Endian.big), xmp: xmp('xmp:Rating="1" photoshop:City="Rome"')),
    'JPEG with shared values': jpeg(
      exif: exif(original: '2024:05:17 12:30:45', rating: 1, latitude: [41, 30, 36]),
    ),
    'PNG': png('IHDR', List.filled(13, 1)),
    'PNG with XMP': png('IHDR', List.filled(13, 1), [
      ('iTXt', [...latin1.encode('XML:com.adobe.xmp'), 0, 0, 0, 0, 0, ...utf8.encode(xmp('xmp:Rating="1"'))]),
      ('IDAT', [1, 2, 3]),
    ]),
    'WebP': webp('VP8L', [0x2F, 0x03, 0xC0, 0x00, 0x10, 1, 2, 3, 4, 5, 6]),
    'WebP with loss': webp('VP8 ', [0, 0, 0, 0x9D, 1, 0x2A, 100, 0, 50, 0, 7]),
  };

  for (final MapEntry(key: name, value: file) in files.entries) {
    test('EDT-12 writes all fields, changes them and erases them again: $name', () {
      final written = write(file, everything);
      expectEverything(read(written));
      final changed = write(
        written,
        const MetadataChange(title: TextChange('A longer title than before'), rating: (stars: 5), addedTags: ['Rome']),
      );
      expect(read(changed).title, 'A longer title than before');
      expect(read(changed).tags, ['favorite', 'Söll', 'Rome']);
      expect(read(changed).taken, date);
      final erased = read(
        write(
          changed,
          const MetadataChange(
            title: TextChange(''),
            description: TextChange(''),
            date: SetDate(null),
            position: (place: null),
            rating: (stars: null),
            removedTags: ['FAVORITE', 'söll', 'rome'],
          ),
        ),
      );
      expect((erased.title, erased.description, erased.taken, erased.rating), (null, null, null, null));
      expect(erased.latitude, isNull);
      expect(erased.tags ?? const [], isEmpty);
    });

    test('LIB-14 a tag changes neither date, position nor rating: $name', () {
      final before = read(file);
      final after = read(write(file, const MetadataChange(addedTags: ['favorite'])));
      expect((after.taken, after.latitude, after.rating), (before.taken, before.latitude, before.rating));
    });
  }

  for (final endian in [Endian.little, Endian.big]) {
    test('EDT-15 EDT-19 all other EXIF fields stay as they are, $endian', () {
      final file = jpeg(exif: cameraExif(endian));
      final before = exifFields(file);
      final after = exifFields(write(file, everything));
      expect(before.keys, containsAll(['main 10f', 'main 110', 'main 131', 'main 132', 'photo 9004', 'photo 927c']));
      for (final MapEntry(:key, :value) in before.entries) {
        if (key != 'photo 9003') expect(after[key], value, reason: key);
      }
      final added = after.keys.toSet().difference(before.keys.toSet());
      expect(added, {'gps 0', 'gps 1', 'gps 2', 'gps 3', 'gps 4'});
      // Maker notes may hold places relative to the start of the block, so they must not move.
      final (old, written) = (latin1.decode(file), latin1.decode(write(file, everything)));
      final notes = String.fromCharCodes([for (var i = 300; i < 400; i++) i % 251]);
      expect(written.indexOf(notes) - written.indexOf('Exif'), old.indexOf(notes) - old.indexOf('Exif'));
    });
  }

  test('EDT-19 a new block holds no camera, no software and no other date', () {
    final written = write(jpeg(), everything);
    expect(exifFields(written).keys, {'photo 9000', 'photo 9003', 'gps 0', 'gps 1', 'gps 2', 'gps 3', 'gps 4'});
    expect(latin1.decode(written).toLowerCase(), isNot(contains('simplyphoto')));
    expect(latin1.decode(written), isNot(contains('CreatorTool')));
  });

  test('EDT-2 only what the user changed is written', () {
    final file = jpeg(exif: cameraExif(Endian.little));
    final written = write(file, const MetadataChange(rating: (stars: 3)));
    expect(exifFields(written), exifFields(file));
    final found = read(written);
    expect((found.title, found.description, found.tags, found.latitude), (null, null, null, null));
    expect(found.rating, 3);
  });

  test('a photo that says it already is not written', () {
    final written = write(jpeg(), const MetadataChange(addedTags: ['Rome']));
    final again = rewriteMetadata(
      MemoryByteSource(written),
      const MetadataChange(addedTags: ['rome']),
      known: const PhotoMetadata(),
    );
    expect(again?.parts, isNull);
    expect(again?.metadata.tags, ['Rome']);
  });

  test('EDT-15 XMP of others stays: properties, languages, packets around it', () {
    final text = xmp(
      'photoshop:City="Rome" exif:GPSAltitude="5/1"',
      '''
<dc:title xmlns:dc="http://purl.org/dc/elements/1.1/"><rdf:Alt><rdf:li xml:lang="x-default">Old</rdf:li><rdf:li xml:lang="de">Alt</rdf:li></rdf:Alt></dc:title>
<a:History xmlns:a="http://example.com/a/"><rdf:Seq><rdf:li rdf:parseType="Resource"><a:Step>One &amp; two</a:Step></rdf:li></rdf:Seq></a:History>''',
    );
    final file = jpeg(xmp: '<?xpacket begin="\uFEFF" id="W5M0"?>$text${' ' * 2000}<?xpacket end="w"?>');
    final written = utf8.decode(write(file, everything), allowMalformed: true);
    for (final part in ['City="Rome"', '>Alt</', 'One &amp; two', '<?xpacket end="w"?>', 'W5M0']) {
      expect(written, contains(part));
    }
    expect(written, isNot(contains('>Old<')));
  });

  test('26.1 texts and keywords in EXIF are read, and updated where they are', () {
    final wide = [
      for (final unit in 'Rom;Italien\u0000'.codeUnits) ...[unit & 0xFF, unit >> 8],
    ];
    final data = ByteData(200)
      ..setUint16(0, 0x4949)
      ..setUint16(2, 42, Endian.little)
      ..setUint32(4, 8, Endian.little)
      ..setUint16(8, 2, Endian.little);
    for (final (at, tag, type, count, place) in [(10, 0x010E, 2, 6, 100), (22, 0x9C9E, 1, wide.length, 120)]) {
      data
        ..setUint16(at, tag, Endian.little)
        ..setUint16(at + 2, type, Endian.little)
        ..setUint32(at + 4, count, Endian.little)
        ..setUint32(at + 8, place, Endian.little);
    }
    data.buffer.asUint8List()
      ..setAll(100, latin1.encode('H\u00FCtte'))
      ..setAll(120, wide);
    final file = jpeg(exif: data.buffer.asUint8List());
    expect(read(file).description, 'Hütte');
    expect(read(file).tags, ['Rom', 'Italien']);
    final written = write(
      file,
      const MetadataChange(description: TextChange('Cabin'), addedTags: ['Berg'], removedTags: ['Rom']),
    );
    expect(read(written).tags, ['Italien', 'Berg']);
    expect(exifFields(written)['main 10e'], '2 ${[...latin1.encode('Cabin'), 0]}');
    // Taking all of them away must not bring the old ones back from EXIF.
    final empty = write(written, const MetadataChange(removedTags: ['Italien', 'Berg']));
    expect(read(empty).tags ?? const [], isEmpty);
  });

  test('EDT-17 shifting keeps photos without a date without one', () {
    const change = MetadataChange(date: ShiftDate(Duration(hours: -2)));
    expect(read(write(jpeg(), change)).taken, isNull);
    expect(read(write(jpeg(exif: cameraExif(Endian.big)), change)).taken, DateTime.utc(2024, 5, 17, 10, 30, 45));
  });

  test('EDT-18 a text is appended unless it is there already', () {
    const more = TextChange.append('in May');
    expect(more.applyTo('Rome'), 'Rome in May');
    expect(more.applyTo('Rome in May'), 'Rome in May');
    expect(more.applyTo(null), 'in May');
    expect(const TextChange(' ').applyTo('Rome'), isNull);
  });

  test('EDT-16 a photo that cannot be written without loss is refused', () {
    const change = MetadataChange(rating: (stars: 1));
    void expectRefused(Uint8List file) => expect(
      () => rewriteMetadata(MemoryByteSource(file), change, known: const PhotoMetadata()),
      throwsA(anyOf(isFormatException, isA<MetadataNotWritable>())),
    );
    expectRefused(jpeg(exif: cameraExif(Endian.big), xmp: '<x:xmpmeta><broken'));
    expectRefused(
      png('IHDR', List.filled(13, 1), [
        ('iTXt', [...latin1.encode('XML:com.adobe.xmp'), 0, 1, 0, 0, 0, 9]),
      ]),
    );
    expect(
      () => write(jpeg(), MetadataChange(description: TextChange('x' * 70000))),
      throwsA(isA<MetadataNotWritable>()),
    );
  });

  test('EDT-15 the picture and everything after it stays, also further images in the file', () {
    // The list of images: the first one, and a second one 40 bytes after the list.
    final list = ByteData(90)
      ..setUint32(0, 0x4D504600)
      ..setUint16(4, 0x4D4D)
      ..setUint16(6, 42)
      ..setUint32(8, 8)
      ..setUint16(12, 1)
      ..setUint16(14, 0xB002)
      ..setUint16(16, 7)
      ..setUint32(18, 32)
      ..setUint32(22, 50)
      ..setUint32(58, 1000)
      ..setUint32(74, 5)
      ..setUint32(78, 86 + picture.length);
    final file = Uint8List.fromList([
      ...[0xFF, 0xD8, 0xFF, 0xE2, 0, 92],
      ...list.buffer.asUint8List(),
      ...picture,
      ...latin1.encode('SECOND'),
    ]);
    int secondOf(Uint8List file) {
      final start = latin1.decode(file).indexOf('MPF\u0000') + 4;
      return start + ByteData.sublistView(file).getUint32(start + 74);
    }

    expect(secondOf(file), latin1.decode(file).indexOf('SECOND'));
    final written = write(file, everything);
    expect(secondOf(written), latin1.decode(written).indexOf('SECOND'));
    final start = latin1.decode(written).indexOf('MPF\u0000') + 4;
    expect(ByteData.sublistView(written).getUint32(start + 54), 1000 + written.length - file.length);
    expect(written.sublist(written.length - 16), file.sublist(file.length - 16));
  });

  test('LIB-16 what only the library knows is kept, and written with the next change', () {
    const known = PhotoMetadata(title: 'From the library', tags: ['Rome', 'summer'], rating: 2);
    final file = write(jpeg(), const MetadataChange(addedTags: ['rome'], rating: (stars: 5)));
    final result = rewriteMetadata(MemoryByteSource(file), const MetadataChange(addedTags: ['favorite']), known: known);
    expect(result?.metadata.tags, ['rome', 'summer', 'favorite']);
    expect((result?.metadata.title, result?.metadata.rating), ('From the library', 5));
  });

  test('NFR-7 no damaged file crashes the writer', () {
    final whole = write(jpeg(exif: cameraExif(Endian.little)), everything);
    for (var i = 0; i < whole.length; i++) {
      for (final broken in [Uint8List.sublistView(whole, 0, i), Uint8List.fromList(whole)..[i] ^= 0xFF]) {
        try {
          rewriteMetadata(MemoryByteSource(broken), everything, known: const PhotoMetadata());
        } on FormatException {
          continue;
        } on MetadataNotWritable {
          continue;
        }
      }
    }
  });
}
