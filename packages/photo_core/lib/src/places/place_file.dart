import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/src/photo_filter.dart';

/// First bytes of a place list, with the version of the format.
const placeFileMark = 'SPPL1';

/// A town for [encodePlaces]. The names are kept by language, the main one under the empty text.
typedef TownEntry = ({Map<String, String> names, int population, double latitude, double longitude});

/// A region for [encodePlaces]. One without a name holds the towns whose region is not known.
typedef RegionEntry = ({String code, Map<String, String> names, PhotoArea area, List<TownEntry> towns});

/// A country for [encodePlaces]. The codes have a space between them, such as `IT ITA`.
typedef CountryEntry = ({
  String codes,
  Map<String, String> names,
  int population,
  PhotoArea area,
  List<RegionEntry> regions,
});

/// Populations are kept as a logarithm in one byte, precise to 7 %.
const _step = 1.072;

/// The byte for [population].
int packPopulation(int population) => (math.log(population + 1) / math.log(_step)).round().clamp(0, 255);

/// The population [packPopulation] made [byte] of, about.
int unpackPopulation(int byte) => math.pow(_step, byte).round() - 1;

/// Degrees are kept in thousandths, about 100 m.
const degreeParts = 1000;

/// Writes the place list that `PlaceList` reads (`AUT-26`).
///
/// Values of the same kind stand together, as that compresses best.
Uint8List encodePlaces({required List<String> languages, required List<CountryEntry> countries}) {
  final out = BytesBuilder();
  void number(int value) => out.add(Uint8List(4)..buffer.asByteData().setUint32(0, value, Endian.little));
  void text(String value) {
    final bytes = utf8.encode(value);
    number(bytes.length);
    out.add(bytes);
  }

  void degrees(List<double> values, int limit) {
    final parts = [for (final value in values) (value * degreeParts).round() + limit * degreeParts];
    for (final shift in const [16, 8, 0]) {
      out.add([for (final part in parts) part >> shift & 255]);
    }
  }

  void areas(List<PhotoArea> areas) {
    degrees([for (final area in areas) area.south ?? 0], 90);
    degrees([for (final area in areas) area.north ?? 0], 90);
    degrees([for (final area in areas) area.west ?? 0], 180);
    degrees([for (final area in areas) area.east ?? 0], 180);
  }

  final regions = [for (final country in countries) ...country.regions];
  final towns = [for (final region in regions) ...region.towns];
  int sum(RegionEntry region) => region.towns.fold(0, (sum, town) => sum + town.population);
  out.add(ascii.encode(placeFileMark));
  text(languages.join('\n'));
  number(countries.length);
  number(regions.length);
  number(towns.length);
  text([for (final country in countries) country.codes].join('\n'));
  for (final country in countries) {
    number(country.regions.length);
  }
  out.add([for (final country in countries) packPopulation(country.population)]);
  areas([for (final country in countries) country.area]);
  text([for (final region in regions) region.code].join('\n'));
  for (final region in regions) {
    number(region.towns.length);
  }
  out.add([for (final region in regions) packPopulation(sum(region))]);
  areas([for (final region in regions) region.area]);
  out.add([for (final town in towns) packPopulation(town.population)]);
  degrees([for (final town in towns) town.latitude], 90);
  degrees([for (final town in towns) town.longitude], 180);
  final names = [
    for (final country in countries) country.names,
    for (final region in regions) region.names,
    for (final town in towns) town.names,
  ];
  for (final language in ['', ...languages]) {
    text(
      [
        for (final name in names)
          // A name that is the same as the main one is left out.
          '${language.isEmpty || name[language] != name[''] ? name[language] ?? '' : ''}\n',
      ].join(),
    );
  }
  return out.toBytes();
}
