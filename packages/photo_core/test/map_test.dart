import 'dart:math';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

import 'timing.dart';

const (double, double) _size = (400, 700);

PhotoPositions _at(List<(double, double)> places) => PhotoPositions(
  ids: Int64List.fromList([for (var i = 0; i < places.length; i++) i + 1]),
  latitudes: Float64List.fromList([for (final (latitude, _) in places) latitude]),
  longitudes: Float64List.fromList([for (final (_, longitude) in places) longitude]),
);

List<PhotoPin> _pins(PhotoPositions photos, MapCamera camera) =>
    mergePins(photos, camera, width: _size.$1, height: _size.$2, pinWidth: 60, pinHeight: 50);

void main() {
  group('camera', () {
    test('a point on the screen and its position belong together', () {
      const camera = MapCamera(latitude: 43.3, longitude: 11.3, zoom: 9.5);
      final (latitude, longitude) = camera.positionAt(30, 600, width: 400, height: 700);
      final (left, top) = camera.toScreen(mapX(longitude), mapY(latitude), width: 400, height: 700);
      expect((left - 30).abs() + (top - 600).abs(), lessThan(1e-6));
      expect(camera.toScreen(mapX(11.3), mapY(43.3), width: 400, height: 700), (200, 350));
    });

    test('MAP-6 all photos are visible', () {
      final photos = _at([(43.3, 11.3), (41.9, 12.5), (45.4, 9.2)]);
      final camera = MapCamera.showing(photos.area ?? fail('has photos'), width: 400, height: 700, margin: 50);
      for (var i = 0; i < photos.length; i++) {
        final (left, top) = camera.toScreen(photos.xs[i], photos.ys[i], width: 400, height: 700);
        expect(left, inInclusiveRange(49, 351));
        expect(top, inInclusiveRange(49, 651));
      }
      expect(camera.zoom, greaterThan(5.5));
    });

    test('MAP-6 the way across the 180th meridian is the short one, and one photo is not zoomed in to the end', () {
      final fiji = _at([(-17, 179), (-18, -179)]).area ?? fail('has photos');
      expect((fiji.west, fiji.east), (179, -179));
      final camera = MapCamera.showing(fiji, width: 400, height: 700);
      expect(camera.longitude.abs(), closeTo(180, 1e-6));
      expect(camera.zoom, greaterThan(6));
      final one = MapCamera.showing(_at([(1, 2)]).area ?? fail('has photos'), width: 400, height: 700);
      expect(one.zoom, 15);
      expect(one.latitude, closeTo(1, 1e-9));
    });

    test('MAP-24 the visible part is an area, also across the 180th meridian and for the whole world', () {
      final area = const MapCamera(latitude: 0, longitude: 180, zoom: 5).areaOn(width: 400, height: 700);
      expect(area.west, greaterThan(170));
      expect(area.east, lessThan(-170));
      final world = const MapCamera(latitude: 0, longitude: 0, zoom: 0).areaOn(width: 600, height: 700);
      expect((world.west, world.east), (-180, 180));
    });
  });

  group('pins', () {
    test('MAP-8 pins never overlap and together count every photo', () {
      final random = Random(5);
      final photos = _at([for (var i = 0; i < 3000; i++) (43 + random.nextDouble() * 2, 11 + random.nextDouble() * 2)]);
      const camera = MapCamera(latitude: 44, longitude: 12, zoom: 6);
      final pins = _pins(photos, camera);
      expect(pins.fold(0, (sum, pin) => sum + pin.count), 3000);
      expect({for (final pin in pins) ...pin.ids}, hasLength(3000));
      for (final zoom in [6.0, 7.5, 8.0]) {
        final moved = MapCamera(latitude: 44, longitude: 12, zoom: zoom);
        final screen = [
          for (final pin in _pins(photos, moved)) moved.toScreen(pin.x, pin.y, width: _size.$1, height: _size.$2),
        ];
        for (final (i, a) in screen.indexed) {
          for (final b in screen.skip(i + 1)) {
            expect((a.$1 - b.$1).abs() >= 59.99 || (a.$2 - b.$2).abs() >= 49.99, isTrue);
          }
        }
      }
    });

    test('MAP-8 zooming in splits pins', () {
      final photos = _at([(43.32, 11.33), (43.32, 11.34), (43.77, 11.25)]);
      int count(double zoom) => _pins(photos, MapCamera(latitude: 43.4, longitude: 11.3, zoom: zoom)).length;
      expect([count(4), count(9)], [1, 2]);
      expect(_pins(photos, const MapCamera(latitude: 43.32, longitude: 11.335, zoom: 14)), hasLength(2));
    });

    test('MAP-8 pins outside the map are left out, those across the 180th meridian are not', () {
      final photos = _at([(0, 179.9), (0, -179.9), (0, 0)]);
      final pins = _pins(photos, const MapCamera(latitude: 0, longitude: 180, zoom: 6));
      expect(pins.single.count, 2);
      expect((pins.single.x - 1).abs(), lessThan(0.001));
    });

    test('MAP-23 a pin has the exact position of one of its photos', () {
      final photos = _at([(10, 10), (10.0001, 10.0001), (10.0005, 10.0005)]);
      final pin = _pins(photos, const MapCamera(latitude: 10, longitude: 10, zoom: 5)).single;
      expect(pin.position, (10.0001, 10.0001));
      expect(pin.area, const PhotoArea(south: 10, north: 10.0005, west: 10, east: 10.0005));
    });

    test('MAP-8 the number is shortened from 10 000', () {
      expect([1, 9999, 10000, 12999, 123456].map(pinLabel), ['1', '9999', '10k', '12k', '123k']);
    });

    test('MAP-9, NFR-3 50 000 photos are merged in under 100 ms', () {
      final random = Random(1);
      final photos = _at([
        for (var i = 0; i < 50000; i++) (random.nextDouble() * 140 - 70, random.nextDouble() * 360 - 180),
      ]);
      const camera = MapCamera(latitude: 20, longitude: 0, zoom: 1);
      _pins(photos, camera);
      expectWithin(const Duration(milliseconds: 100), () => _pins(photos, camera));
    });
  });

  test('MAP-20, MAP-21 a filter falls into its conditions, and each can be left out', () {
    final filter = PhotoFilter(
      place: 'Pets',
      album: const FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 0)),
      words: 'cat dog',
      withTags: const ['Rome', 'favorite'],
      withoutTags: const ['Blurred'],
      isWithoutLabels: true,
      taken: DayRange(from: DateTime.utc(2024)),
      area: const PhotoArea(south: 1, north: 2),
      minRating: 3,
      kind: PhotoKind.image,
    );
    final conditions = conditionsOf(filter);
    expect(conditions.map((condition) => condition.kind), [
      ConditionKind.folder,
      ConditionKind.text,
      ConditionKind.tag,
      ConditionKind.favourites,
      ConditionKind.tag,
      ConditionKind.other,
      ConditionKind.date,
      ConditionKind.area,
      ConditionKind.other,
      ConditionKind.other,
    ]);
    expect(conditions.first.rest.album, isNull);
    expect(conditions[2].only, const PhotoFilter(withTags: ['Rome']));
    expect(conditions[2].rest.withTags, ['favorite']);
    expect(conditions[4].rest.withoutTags, isEmpty);
    var rest = filter;
    while (!rest.isEmpty) {
      rest = conditionsOf(rest).first.rest;
    }
    expect(conditionsOf(const PhotoFilter()), isEmpty);
    expect(
      conditionsOf(const PhotoFilter(withTags: ['a', 'b'], isUntagged: true)).single.rest,
      const PhotoFilter(),
      reason: 'tags or none is one condition',
    );
    const favourites = PhotoFilter(album: FixedAlbumId(FixedAlbum.favourites));
    expect(conditionsOf(favourites).single.kind, ConditionKind.favourites);
  });

  test('MAP-25, EDT-9 the memory of the map keeps its view, filter and the last 25 positions', () {
    var memory = const MapMemory().showing(
      const MapCamera(latitude: 43.3, longitude: 11.3, zoom: 9.5),
      const PhotoFilter(words: 'cat'),
    );
    for (var i = 0; i < 30; i++) {
      memory = memory.using((i.toDouble(), 1));
    }
    memory = memory.using((20, 1));
    final read = MapMemory.decode(memory.encode());
    expect(read.camera, memory.camera);
    expect(read.filter, const PhotoFilter(words: 'cat'));
    expect(read.positions, hasLength(25));
    expect(read.positions.take(3), [(20, 1), (29, 1), (28, 1)]);
    expect(MapMemory.decode(const MapMemory().encode()).camera, isNull);
    for (final damaged in ['{}', '{"version":1,"filter":{},"positions":[[91,0]]}', '[]']) {
      expect(() => MapMemory.decode(damaged), throwsFormatException);
    }
  });

  test('MAP-21 conditions can be taken out of a filter one by one', () {
    const filter = PhotoFilter(words: 'cat', withTags: ['Pets', 'Home']);
    final [text, pets, home] = conditionsOf(filter);
    expect(filterWithout(filter, [pets.only]), const PhotoFilter(words: 'cat', withTags: ['Home']));
    expect(filterWithout(filter, [home.only, pets.only, text.only]).isEmpty, isTrue);
  });
}
