import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  (double, double, double?, String?)? position(String link) => switch (GeoLink.parse(link)) {
    GeoPosition(:final latitude, :final longitude, :final zoom, :final name) => (latitude, longitude, zoom, name),
    _ => null,
  };

  group('MAP-27 a geo link', () {
    test('has a position, a zoom and a name', () {
      expect(position('geo:43.32,-11.33'), (43.32, -11.33, null, null));
      expect(position('GEO:43.32,11.33,120;crs=wgs84;u=5?z=12'), (43.32, 11.33, 12, null));
      expect(position('geo:0,0?q=43.32,11.33(Old+town%2C%20Siena)'), (43.32, 11.33, null, 'Old town, Siena'));
      expect(position('geo:43.32,11.33?q=Siena'), (43.32, 11.33, null, 'Siena'));
    });

    test('may only name a place', () {
      expect((GeoLink.parse('geo:0,0?q=Siena')! as GeoSearch).text, 'Siena');
    });

    test('has a zoom that the map can show', () {
      expect(position('geo:1,2?z=999')?.$3, mapZoomRange.$2);
      expect(position('geo:1,2?z=NaN')?.$3, isNull);
    });

    test('EXT-2 is refused if it is no position', () {
      for (final link in ['geo:', 'geo:abc', 'geo:91,0', 'geo:0,181', 'geo:1', 'geo:NaN,1', 'geo:1e3,1', 'https://x']) {
        expect(GeoLink.parse(link), isNull, reason: link);
      }
      expect(GeoLink.parse('geo:0,0?q=%E0%A4%A'), isNull);
    });

    test('GAL-34 is what another app gets', () {
      expect(const GeoPosition(43.32, -11.33, zoom: 12.4).link, 'geo:43.320000,-11.330000?z=12');
      expect(position(const GeoPosition(1, 2).link), (1, 2, null, null));
    });
  });

  group('25.1 a request', () {
    ForeignFile file(String name, {String? type, String? path, bool isFolder = false, bool isReadable = true}) =>
        ForeignFile(
          uri: 'content://x',
          name: name,
          mimeType: type,
          volume: path == null ? null : 'primary',
          path: path,
          isFolder: isFolder,
          isReadable: isReadable,
        );
    AppRequest view(ForeignFile? file) => AppRequest.read(RequestAction.view, link: 'content://x', file: file);

    test('VIE-22 shows a photo or a video', () {
      expect((view(file('a.jpg')) as ViewPhoto).kind, PhotoKind.image);
      expect(view(file('a.djvu', type: 'image/vnd.djvu')), isNot(isA<ViewPhoto>()), reason: 'LIB-23');
      const avi = ForeignFile(uri: 'content://other/1', name: 'a.avi', mimeType: 'video/avi', playsAvi: false);
      expect((avi.kind, file('a.avi', type: 'video/avi').kind), (null, PhotoKind.video), reason: 'LIB-24');
      expect((view(file('a', type: 'video/mp4')) as ViewPhoto).kind, PhotoKind.video);
    });

    test('VIE-24 opens a folder or a pattern as a gallery', () {
      final folder = view(file('Trip', path: 'Pictures/Trip', isFolder: true)) as OpenFolder;
      expect(folder.pattern, contains('Pictures/Trip'));
      final pattern = view(file('*.jpg', path: 'Pictures/Trip/*.jpg', isReadable: false)) as OpenFolder;
      expect(pattern.pattern, '/Pictures/Trip/%.jpg');
    });

    test('VIE-25, EXT-2 names what is missing or unknown', () {
      expect((view(file('a.jpg', isReadable: false)) as MissingFile).name, 'a.jpg');
      expect((view(file('a.pdf', type: 'application/pdf')) as RefusedRequest).name, 'a.pdf');
      expect(view(null), isA<RefusedRequest>());
      expect(AppRequest.read(RequestAction.view, link: 'geo:91,0'), isA<RefusedRequest>());
    });

    test('ALB-6 opens an album file', () {
      expect(view(file('Trips.spalbum', type: 'application/octet-stream')), isA<OpenAlbum>());
    });

    test('edits a photo', () {
      expect(AppRequest.read(RequestAction.edit, link: 'content://x', file: file('a.jpg')), isA<EditPhoto>());
      expect(AppRequest.read(RequestAction.edit, link: 'geo:1,2'), isA<RefusedRequest>());
    });

    test('GAL-33 lets the user choose photos of the wanted types', () {
      final request =
          AppRequest.read(RequestAction.pick, mimeTypes: ['image/PNG', 'text/plain'], isMultiple: true) as PickPhotos;
      expect(request.mimeTypes, ['image/png']);
      expect(request.isMultiple, isTrue);
      expect(photoTypes(['image/*', '*/*']), isEmpty);
      expect(photoTypes(['vnd.android.cursor.dir/image']), ['image/*']);
      // It is used in a pattern of the library.
      expect(photoTypes(['image/[a-z]', "image/x' OR 1"]), isEmpty);
    });

    test('GAL-34 lets the user choose a position', () {
      expect((AppRequest.read(RequestAction.pick, link: 'geo:0,0') as PickPosition).start, isNull);
      expect((AppRequest.read(RequestAction.pick, link: 'geo:43.3,11.3') as PickPosition).start?.latitude, 43.3);
    });
  });

  test('GAL-33 the wanted types are never stored', () {
    final options = const LibraryOptions().withTypes(['image/png']);
    expect(options, isNot(const LibraryOptions()));
    expect(LibraryOptions.decode(options.encode()).mimeTypes, isEmpty);
  });
}
