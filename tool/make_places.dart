// Makes assets/places.bin.gz, the place list of the app (requirements.md, AUT-26), and assets/places.txt with its
// date, from the downloads of GeoNames (https://download.geonames.org/export/dump/, CC BY 4.0).
//
// Download and unpack into one folder: cities5000.zip, cities500.zip, alternateNamesV2.zip, admin1CodesASCII.txt,
// countryInfo.txt. Then run in the project folder:
//
//   dart run tool/make_places.dart <folder> <date of the download, such as 2026-12-27>

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:photo_core/places_tool.dart';

/// The languages of the app (NFR-15), each with the codes GeoNames uses for it, the best one first.
const _languages = {
  'en': ['en'],
  'ar': ['ar'],
  'zh-Hans': ['zh-Hans', 'zh-CN', 'zh'],
  'zh-Hant': ['zh-Hant', 'zh-TW', 'zh-HK'],
  'nl': ['nl'],
  'fr': ['fr'],
  'de': ['de'],
  'he': ['he', 'iw'],
  'hi': ['hi'],
  'id': ['id'],
  'it': ['it'],
  'ja': ['ja'],
  'pl': ['pl'],
  'pt': ['pt-BR', 'pt'],
  'ro': ['ro'],
  'ru': ['ru'],
  'es': ['es'],
  'tr': ['tr'],
  'uk': ['uk'],
};

/// Parts of a town, and places nobody lives in any more.
const _noTowns = {'PPLX', 'PPLA5', 'PPLH', 'PPLQ', 'PPLW', 'PPLCH'};

/// Such a number of towns fits what requirements.md asks for. Another one hints at a changed download.
const _expectedTowns = (60000, 75000);

Stream<List<String>> _rows(String folder, String name) =>
    File(p.join(folder, name))
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((line) => line.isNotEmpty && !line.startsWith('#'))
        .map((line) => line.split('\t'));

/// The best name of a place in one language.
class _Name {
  _Name(this.text, this.rank);

  final String text;
  final int rank;
}

enum _Kind { country, region, town }

/// How good a name is, by its marks. A country has the short form of its usual name, a region may have any short one.
int _rankOf(_Kind kind, {required bool isPreferred, required bool isShort}) => switch (kind) {
  _Kind.town => isPreferred ? 3 : (isShort ? 0 : 1),
  _Kind.region => isShort ? (isPreferred ? 3 : 2) : (isPreferred ? 1 : 0),
  _Kind.country => isPreferred ? (isShort ? 3 : 2) : (isShort ? 0 : 1),
};

Future<Map<int, Map<String, String>>> _readNames(String folder, Map<int, _Kind> wanted) async {
  final languageOf = {
    for (final MapEntry(key: language, value: codes) in _languages.entries)
      for (final (i, code) in codes.indexed) code: (language, codes.length - i),
  };
  final best = <int, Map<String, _Name>>{};
  await for (final row in _rows(folder, 'alternateNamesV2.txt')) {
    final language = languageOf[row[2]];
    if (language == null) continue;
    final id = int.parse(row[1]);
    final kind = wanted[id];
    if (kind == null) continue;
    bool isMarked(int column) => row.length > column && row[column] == '1';
    // Slang and names of the past are no help on a map.
    if (isMarked(6) || isMarked(7)) continue;
    final (name, precision) = language;
    // The main name of a country or region is English, and shorter than those here.
    if (name == 'en' && kind != _Kind.town) continue;
    final rank = _rankOf(kind, isPreferred: isMarked(4), isShort: isMarked(5)) * 10 + precision;
    final names = best.putIfAbsent(id, () => {});
    // Among equal ones the first in the file is the oldest, and most often the usual one.
    if ((names[name]?.rank ?? -1) < rank) names[name] = _Name(row[3].trim(), rank);
  }
  return {
    for (final MapEntry(key: id, value: names) in best.entries)
      id: {for (final MapEntry(key: language, value: name) in names.entries) language: name.text},
  };
}

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    stderr.writeln('Usage: dart run tool/make_places.dart <folder with the downloads> <date>');
    exitCode = 64;
    return;
  }
  final [folder, stamp] = arguments;
  final countries = <String, ({int id, String codes, String name, int population})>{};
  await for (final row in _rows(folder, 'countryInfo.txt')) {
    // Countries of the past have no number any more.
    if (row[16].isEmpty) continue;
    countries[row[0]] = (
      id: int.parse(row[16]),
      codes: [row[0], row[1], if (row[0] == 'GB') 'UK'].join(' '),
      name: row[4],
      population: int.parse(row[7]),
    );
  }
  final regions = <String, ({int id, String name})>{};
  await for (final row in _rows(folder, 'admin1CodesASCII.txt')) {
    regions[row[0]] = (id: int.parse(row[3]), name: row[1]);
  }
  final townRows = [
    await for (final row in _rows(folder, 'cities5000.txt'))
      if (!_noTowns.contains(row[7]) && countries.containsKey(row[8])) row,
  ];
  // Smaller towns show how far a region reaches.
  final positions = <String, (List<double>, List<double>)>{};
  await for (final row in _rows(folder, 'cities500.txt')) {
    for (final key in [row[8], '${row[8]}.${row[10]}']) {
      positions.putIfAbsent(key, () => ([], []))
        ..$1.add(double.parse(row[4]))
        ..$2.add(double.parse(row[5]));
    }
  }
  final names = await _readNames(folder, {
    for (final row in townRows) int.parse(row[0]): _Kind.town,
    for (final region in regions.values) region.id: _Kind.region,
    for (final country in countries.values) country.id: _Kind.country,
  });
  Map<String, String> namesOf(int id, String name) => {'': name, ...?names[id]};

  PhotoArea? areaFor(String key) {
    final found = positions[key];
    final area = found == null ? null : areaOf(found.$1, found.$2);
    if (area case PhotoArea(:final south?, :final north?, :final west?, :final east?)) {
      const margin = 0.1;
      return PhotoArea(
        south: math.max(-90, south - margin),
        north: math.min(90, north + margin),
        west: wrapLongitude(west - margin),
        east: wrapLongitude(east + margin),
      );
    }
    return null;
  }

  final towns = <String, List<TownEntry>>{};
  for (final row in townRows) {
    final key = '${row[8]}.${row[10]}';
    towns.putIfAbsent(regions.containsKey(key) ? key : '${row[8]}.', () => []).add((
      names: namesOf(int.parse(row[0]), row[1]),
      population: int.parse(row[14]),
      latitude: double.parse(row[4]),
      longitude: double.parse(row[5]),
    ));
  }
  for (final list in towns.values) {
    list.sort((a, b) => b.population.compareTo(a.population));
  }
  final entries = <CountryEntry>[
    for (final MapEntry(key: code, value: country) in countries.entries)
      if (areaFor(code) case final area?)
        (
          codes: country.codes,
          names: namesOf(country.id, country.name),
          population: country.population,
          area: area,
          regions: [
            for (final MapEntry(:key, value: region) in regions.entries)
              if (key.startsWith('$code.'))
                if (areaFor(key) case final area?)
                  (
                    code: key.substring(code.length + 1),
                    names: namesOf(region.id, region.name),
                    area: area,
                    towns: towns[key] ?? const [],
                  ),
            if (towns['$code.'] case final rest?) (code: '', names: const <String, String>{}, area: area, towns: rest),
          ],
        ),
  ];
  final regionCount = entries.fold(0, (sum, country) => sum + country.regions.length);
  final townCount = entries.fold(
    0,
    (sum, country) => sum + country.regions.fold(0, (sum, region) => sum + region.towns.length),
  );
  if (townCount < _expectedTowns.$1 || townCount > _expectedTowns.$2) {
    stderr.writeln('$townCount towns, that is not plausible. Nothing was written.');
    exitCode = 1;
    return;
  }
  final bytes = encodePlaces(languages: _languages.keys.toList(), countries: entries);
  // What was written must be readable.
  PlaceList.decode(bytes);
  final file = File('assets/places.bin.gz');
  await file.parent.create();
  await file.writeAsBytes(GZipCodec(level: 9).encode(bytes));
  // The app gives all photos their towns again when this changes, as the numbers of the towns are then others.
  await File('assets/places.txt').writeAsString('$stamp\n');
  stdout.writeln(
    '${entries.length} countries, $regionCount regions, $townCount towns: ${bytes.length} bytes, '
    '${file.lengthSync()} compressed.',
  );
}
