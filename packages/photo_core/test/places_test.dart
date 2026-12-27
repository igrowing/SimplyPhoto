import 'dart:io';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:photo_core/places_tool.dart' show encodePlaces;
import 'package:test/test.dart';

const _area = PhotoArea(south: 1, north: 2, west: 3, east: 4);

PlaceList _list() => PlaceList.decode(
  encodePlaces(
    languages: ['en', 'de', 'zh-Hans', 'zh-Hant'],
    countries: [
      (
        codes: 'IT ITA',
        names: {'': 'Italy', 'de': 'Italien', 'zh-Hans': '意大利'},
        population: 60000000,
        area: _area,
        regions: [
          (
            code: '16',
            names: {'': 'Tuscany', 'de': 'Toskana'},
            area: _area,
            towns: [
              (names: {'': 'Florence', 'de': 'Florenz'}, population: 350000, latitude: 43.779, longitude: 11.246),
              (names: {'': 'Siena'}, population: 50000, latitude: 43.318, longitude: 11.331),
            ],
          ),
        ],
      ),
      (
        codes: 'US USA',
        names: {'': 'United States'},
        population: 300000000,
        area: const PhotoArea(south: 18, north: 71, west: 172, east: -67),
        regions: [
          (
            code: 'IL',
            names: {'': 'Illinois'},
            area: _area,
            towns: [
              (names: {'': 'Springfield'}, population: 116000, latitude: 39.8, longitude: -89.644),
            ],
          ),
          (
            code: 'MA',
            names: {'': 'Massachusetts'},
            area: _area,
            towns: [
              (names: {'': 'Springfield'}, population: 153000, latitude: 42.101, longitude: -72.59),
              (names: {'': 'West Springfield'}, population: 28000, latitude: 42.107, longitude: -72.62),
              (names: {'': "Coeur d'Alène-Ouest"}, population: 6000, latitude: 60, longitude: 179.999),
            ],
          ),
          (code: '', names: {}, area: _area, towns: []),
        ],
      ),
    ],
  ),
);

void main() {
  final list = _list();
  List<String> search(String text, {String? language}) => [
    for (final PlaceHit(:names) in list.search(text, language: language, limit: 6))
      [names.town ?? '-', names.region ?? '-', names.country ?? '-'].join('/'),
  ];

  group('nearest town', () {
    test('AUT-26 is within 25 km or none', () {
      expect(list.namesOfTown(list.nearestTown(43.4, 11.3) ?? -1, null).town, 'Siena');
      expect(list.nearestTown(44.2, 11.246), isNull);
      // 24.9 and 25.1 km north of Florence.
      expect(list.nearestTown(43.779 + 24.9 / 111.195, 11.246), 0);
      expect(list.nearestTown(43.779 + 25.1 / 111.195, 11.246), isNull);
    });

    test('AUT-26 across the 180th meridian', () {
      final town = list.nearestTown(60, -179.9);
      expect(town, isNotNull);
      expect(list.nearestTown(60, -179), isNull);
    });
  });

  test('AUT-19, AUT-21 names are in the language asked for, otherwise the main ones', () {
    expect(list.namesOfTown(0, 'de').parts, ['Florenz', 'Toskana', 'Italien']);
    expect(list.namesOfTown(0, 'zh-Hant').parts, ['Florence', 'Tuscany', '意大利']);
    expect(list.namesOfTown(1, null).parts, ['Siena', 'Tuscany', 'Italy']);
    expect(const PlaceNames(town: 'Rome', region: 'Rome', country: 'Italy').parts, ['Rome', 'Italy']);
  });

  test('the language of the phone is found in the list', () {
    const languages = ['en', 'de', 'he', 'id', 'pt', 'zh-Hans', 'zh-Hant'];
    const expected = {
      'de-AT': 'de',
      'pt_BR': 'pt',
      'iw': 'he',
      'zh': 'zh-Hans',
      'zh-TW': 'zh-Hant',
      'zh-Hant-HK': 'zh-Hant',
      'zh-Hans-HK': 'zh-Hans',
      'fi': null,
    };
    for (final MapEntry(key: tag, value: language) in expected.entries) {
      expect(placeLanguage(tag, languages), language, reason: tag);
    }
  });

  group('search', () {
    test('MAP-14 exact names first, then beginnings, then words, the larger place first', () {
      expect(search('springfield'), [
        'Springfield/Massachusetts/United States',
        'Springfield/Illinois/United States',
        'West Springfield/Massachusetts/United States',
      ]);
    });

    test('MAP-14 beginnings come before words', () {
      expect(search('s').take(3), [
        'Springfield/Massachusetts/United States',
        'Springfield/Illinois/United States',
        'Siena/Tuscany/Italy',
      ]);
      expect(search('s')[3], '-/-/United States');
    });

    test('MAP-14 ignores case, accents, hyphens and apostrophes, and knows other languages', () {
      for (final text in ['coeur dalene', 'CŒUR D’ALENE OUEST', "coeur d'alène-o"]) {
        expect(search(text).single, startsWith('Coeur'), reason: text);
      }
      expect(search('florenz'), ['Florence/Tuscany/Italy']);
      expect(search('意大利', language: 'de'), ['-/-/Italien']);
    });

    test('MAP-15 a region or country restricts, by name or code', () {
      for (final text in ['Springfield, Illinois', 'springfield, il', 'Springfield Illinois', 'springfield, IL, usa']) {
        expect(search(text), ['Springfield/Illinois/United States'], reason: text);
      }
      expect(search('Siena Italien'), ['Siena/Tuscany/Italy']);
      expect(search('Siena, us'), isEmpty);
      expect(search('Siena,'), ['Siena/Tuscany/Italy']);
      expect(search('usa').first, '-/-/United States');
    });

    test('MAP-13 a hit has an area; MAP-17 nothing is found for nonsense', () {
      expect(list.search('tuscany', language: null, limit: 6).single.area, _area);
      final area = list.search('siena', language: null, limit: 6).single.area;
      expect(area.south, lessThan(43.31));
      expect(area.north, greaterThan(43.33));
      expect(search('xyzzy'), isEmpty);
      expect(search(' ,- '), isEmpty);
      expect(list.search('s', language: null, limit: 2), hasLength(2));
    });
  });

  test('foldText makes spellings equal', () {
    expect(foldText('  Łódź–Śródmieście '), 'lodz srodmiescie');
    expect(foldText('İstanbul'), 'istanbul');
    expect(foldText('Ёлка Київ'), 'елка киів');
    expect(foldText('Straße'), 'strasse');
  });

  test('a damaged file is refused', () {
    expect(() => PlaceList.decode(Uint8List.fromList([1, 2, 3])), throwsFormatException);
    expect(() => PlaceList.decode(Uint8List.fromList('SPPL1abc'.codeUnits)), throwsFormatException);
  });

  group('the list of the app', () {
    late PlaceList places;
    setUpAll(
      () => places = PlaceList.decode(
        Uint8List.fromList(gzip.decode(File('../../assets/places.bin.gz').readAsBytesSync())),
      ),
    );

    test('AUT-26, NFR-15 has the towns and all languages of the app', () {
      expect(places.townCount, inInclusiveRange(60000, 70000));
      expect(places.languages, hasLength(19));
      final siena = places.nearestTown(43.3186, 11.3308) ?? -1;
      expect(places.namesOfTown(siena, 'ru').parts, ['Сиена', 'Тоскана', 'Италия']);
    });

    test('MAP-14 finds places by their usual names', () {
      const expected = {
        'München': 'Munich',
        'koln': 'Cologne',
        'モスクワ': 'Moscow',
        'Springfield, Illinois': 'Springfield',
        'Paris France': 'Paris',
        'new york city': 'New York',
      };
      for (final MapEntry(key: text, value: town) in expected.entries) {
        final hits = places.search(text, language: null, limit: 6);
        expect(hits.map((hit) => hit.names.town), contains(town), reason: text);
      }
      expect(places.search('germany', language: 'de', limit: 6).first.names.country, 'Deutschland');
    });

    test('NFR-3 50 000 photos get their towns in under 3 seconds', () {
      final watch = Stopwatch()..start();
      for (var i = 0; i < 50000; i++) {
        places.nearestTown(i % 700 / 10 - 10, i % 3600 / 10 - 180);
      }
      expect(watch.elapsedMilliseconds, lessThan(3000));
    });
  });
}
