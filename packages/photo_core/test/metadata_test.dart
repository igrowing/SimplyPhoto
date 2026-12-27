import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

import 'photo_files.dart';

PhotoMetadata? read(Uint8List file) => readMetadata(MemoryByteSource(file));

void main() {
  const date = '2024:05:17 12:30:45';
  final taken = DateTime.utc(2024, 5, 17, 12, 30, 45);

  for (final endian in [Endian.little, Endian.big]) {
    test('LIB-11 reads date, rating and position from EXIF, $endian', () {
      final found = read(
        jpeg(
          exif: exif(original: date, rating: 4, latitude: [41, 30, 36], south: 'S', endian: endian),
        ),
      );
      expect(found?.taken, taken);
      expect(found?.rating, 4);
      expect(found?.latitude, closeTo(-41.51, 1e-9));
      expect(found?.longitude, closeTo(41.51, 1e-9));
    });
  }

  test('LIB-11 the change date of EXIF is not the date taken', () {
    expect(read(jpeg(exif: exif(changed: date)))?.taken, isNull);
  });

  test('LIB-12 a photo without metadata has no date, position or rating', () {
    final found = read(jpeg());
    expect(found, isNotNull);
    expect(found?.taken, isNull);
    expect(found?.latitude, isNull);
    expect(found?.rating, isNull);
  });

  test('LIB-13 position 0, 0 and impossible positions are none', () {
    expect(read(jpeg(exif: exif(latitude: [0, 0, 0])))?.latitude, isNull);
    expect(read(jpeg(exif: exif(latitude: [95, 0, 0])))?.latitude, isNull);
  });

  test('LIB-11 reads XMP, and EXIF wins', () {
    final text = xmp(
      'exif:DateTimeOriginal="2020-01-02T03:04:05+02:00" exif:GPSLatitude="41,24.5N" exif:GPSLongitude="2,9,36W" xmp:Rating="3"',
    );
    final found = read(jpeg(xmp: text));
    expect(found?.taken, DateTime.utc(2020, 1, 2, 3, 4, 5));
    expect(found?.latitude, closeTo(41.408333, 1e-6));
    expect(found?.longitude, closeTo(-2.16, 1e-9));
    expect(found?.rating, 3);
    expect(
      read(
        jpeg(
          exif: exif(original: date),
          xmp: text,
        ),
      )?.taken,
      taken,
    );
    expect(
      read(
        jpeg(
          exif: exif(original: date),
          xmp: text,
        ),
      )?.rating,
      3,
    );
  });

  test('26.2 reads photoshop:DateCreated and xmp:CreateDate', () {
    expect(read(jpeg(xmp: xmp('photoshop:DateCreated="2020-01-02"')))?.taken, DateTime.utc(2020, 1, 2));
    expect(read(jpeg(xmp: xmp('xmp:CreateDate="2020-01-02T03:04"')))?.taken, DateTime.utc(2020, 1, 2, 3, 4));
  });

  test('26.1 reads EXIF and XMP of PNG and WebP', () {
    final text = utf8.encode(xmp('xmp:Rating="5"'));
    expect(read(png('eXIf', exif(original: date)))?.taken, taken);
    expect(read(png('iTXt', [...latin1.encode('XML:com.adobe.xmp'), 0, 0, 0, 0, 0, ...text]))?.rating, 5);
    expect(read(webp('EXIF', exif(original: date)))?.taken, taken);
    expect(read(webp('XMP ', text))?.rating, 5);
  });

  test('NFR-7 a damaged file throws a FormatException or gives nothing, whatever is cut or changed', () {
    final whole = jpeg(
      exif: exif(original: date, latitude: [41, 30, 36]),
      xmp: xmp('xmp:Rating="5"'),
    );
    for (var i = 0; i < whole.length; i++) {
      for (final broken in [Uint8List.sublistView(whole, 0, i), Uint8List.fromList(whole)..[i] ^= 0xFF]) {
        try {
          read(broken);
        } on FormatException {
          continue;
        }
      }
    }
  });

  test('one damaged block does not hide the other', () {
    expect(read(jpeg(exif: Uint8List(20), xmp: xmp('xmp:Rating="5"')))?.rating, 5);
    expect(() => read(jpeg(exif: Uint8List(20))), throwsFormatException);
  });

  test('PRD-4 impossible dates are unknown', () {
    for (final text in [
      '0000:00:00 00:00:00',
      '    :  :     :  :  ',
      '2024:02:30 10:00:00',
      '2024:05:17 25:00:00',
      '',
    ]) {
      expect(parsePhotoDate(text), isNull, reason: text);
    }
  });

  test('other formats give null', () => expect(read(Uint8List.fromList(latin1.encode('GIF89a..........'))), isNull));

  test('DET-4 reads how the photo was taken, and only what is known', () {
    final data = ByteData(300);
    void entry(int at, int tag, int type, int count, int value) {
      data
        ..setUint16(at, tag, Endian.little)
        ..setUint16(at + 2, type, Endian.little)
        ..setUint32(at + 4, count, Endian.little)
        ..setUint32(at + 8, value, Endian.little);
    }

    void fraction(int at, int numerator, int denominator) => data
      ..setInt32(at, numerator, Endian.little)
      ..setInt32(at + 4, denominator, Endian.little);

    data
      ..setUint8(0, 0x49)
      ..setUint8(1, 0x49)
      ..setUint32(4, 8, Endian.little)
      ..setUint16(8, 2, Endian.little)
      ..setUint16(60, 10, Endian.little);
    entry(10, 0x010F, 2, 5, 200);
    entry(22, 0x8769, 4, 1, 60);
    data.buffer.asUint8List().setAll(200, latin1.encode('Acme\u0000'));
    entry(62, 0x829A, 5, 1, 210);
    entry(74, 0x829D, 5, 1, 218);
    entry(86, 0x8822, 3, 1, 3);
    entry(98, 0x8827, 3, 1, 400);
    entry(110, 0x9204, 10, 1, 226);
    entry(122, 0x9207, 3, 1, 5);
    entry(134, 0x9209, 3, 1, 0x10);
    entry(146, 0x920A, 5, 1, 234);
    entry(158, 0xA403, 3, 1, 1);
    entry(170, 0xA405, 3, 1, 27);
    fraction(210, 1, 250);
    fraction(218, 18, 10);
    fraction(226, -2, 3);
    fraction(234, 0, 0);
    final found = readCameraData(MemoryByteSource(jpeg(exif: data.buffer.asUint8List())));
    expect((found.camera, found.lens, found.iso), ('Acme', null, 400));
    expect((found.exposureMode, found.metering), (ExposureMode.aperturePriority, MeteringMode.pattern));
    expect((found.flashFired, found.isWhiteBalanceAuto, found.focalLength), (false, false, null));
    expect(found.focalLength35mm, 27);
    expect((found.shutter, found.aperture), (0.004, 1.8));
    expect(found.compensation, closeTo(-0.6667, 0.001));
    expect(readCameraData(MemoryByteSource(jpeg())).camera, isNull);
    // 0 stands for an unknown length.
    entry(170, 0xA405, 3, 1, 0);
    expect(readCameraData(MemoryByteSource(jpeg(exif: data.buffer.asUint8List()))).focalLength35mm, isNull);
  });
}
