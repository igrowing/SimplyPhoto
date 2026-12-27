import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/places/fold_text.dart';
import 'package:photo_core/src/places/geo_math.dart';
import 'package:photo_core/src/places/place_file.dart';

/// How far a photo may be from the town it gets (`AUT-26`).
const townDistance = 25000.0;

/// Where a photo was taken, in one language. What is not known is `null` (`AUT-19`).
class PlaceNames {
  /// Creates it.
  const PlaceNames({this.town, this.region, this.country});

  /// Town.
  final String? town;

  /// Region, such as a state or province.
  final String? region;

  /// Country.
  final String? country;

  /// The known names, the most precise first. A region with the name of its town is left out.
  List<String> get parts => {?town, ?region, ?country}.toList();

  @override
  bool operator ==(Object other) =>
      other is PlaceNames && other.town == town && other.region == region && other.country == country;

  @override
  int get hashCode => Object.hash(town, region, country);
}

/// A place found by its name (`MAP-13`).
class PlaceHit {
  /// Creates the hit.
  const PlaceHit({required this.names, required this.area});

  /// Its names (`MAP-16`).
  final PlaceNames names;

  /// The part of the map to show.
  final PhotoArea area;
}

/// The best language of a list for a [tag] such as `de`, `pt-BR` or `zh-Hant-TW`, `null` if it has none.
String? placeLanguage(String tag, Iterable<String> languages) {
  final [language, ...others] = tag.replaceAll('_', '-').split('-');
  if (language == 'zh') {
    final isTraditional = others.any(const {'Hant', 'TW', 'HK', 'MO'}.contains) && !others.contains('Hans');
    return isTraditional ? 'zh-Hant' : 'zh-Hans';
  }
  // The codes Java used for a long time.
  final code = const {'iw': 'he', 'in': 'id'}[language] ?? language;
  return languages.contains(code) ? code : null;
}

/// The towns, regions and countries of the world (`AUT-26`). Works on the bytes of the file itself.
///
/// A place has a number: first the countries, then the regions, then the towns.
class PlaceList {
  /// Reads what `encodePlaces` wrote. Throws a [FormatException] for anything else.
  factory PlaceList.decode(Uint8List bytes) {
    try {
      return PlaceList._(_Reader(bytes));
    } on RangeError {
      throw const FormatException('The place list is cut off');
    }
  }

  PlaceList._(_Reader reader) {
    if (reader.mark() != placeFileMark) throw const FormatException('Not a place list');
    languages = reader.text().split('\n');
    final (countries, regions, towns) = (reader.number(), reader.number(), reader.number());
    _countryCount = countries;
    _regionCount = regions;
    townCount = towns;
    _countryCodes = [for (final codes in reader.text().split('\n')) codes.split(' ')];
    _countryOfRegion = _groups(reader, countries, regions);
    _populations = Uint8List(countries + regions + towns)..setAll(0, reader.bytes(countries));
    final countryAreas = reader.areas(countries);
    _regionCodes = reader.text().split('\n');
    _regionOfTown = _groups(reader, regions, towns);
    _populations.setAll(countries, reader.bytes(regions));
    _areas = [...countryAreas, ...reader.areas(regions)];
    _populations.setAll(countries + regions, reader.bytes(towns));
    _latitudes = reader.degrees(towns, 90);
    _longitudes = reader.degrees(towns, 180);
    for (final language in ['', ...languages]) {
      _names[language] = _NameColumn(reader.block());
    }
  }

  /// The languages with names, such as `de` or `zh-Hans`.
  late final List<String> languages;

  /// Number of towns.
  late final int townCount;

  late final int _countryCount;
  late final int _regionCount;
  late final List<List<String>> _countryCodes;
  late final List<String> _regionCodes;
  late final Uint16List _countryOfRegion;
  late final Uint16List _regionOfTown;
  late final Uint8List _populations;
  late final List<PhotoArea> _areas;
  late final Float64List _latitudes;
  late final Float64List _longitudes;
  final _names = <String, _NameColumn>{};

  /// The towns from south to north.
  late final _bySouth = Uint32List.fromList(
    List.generate(townCount, (town) => town)..sort((a, b) => _latitudes[a].compareTo(_latitudes[b])),
  );

  /// The names of all languages, ready for searching.
  late final List<_SearchText> _searchTexts = [
    for (final column in _names.values) _SearchText(column, _countryCount + _regionCount + townCount),
  ];

  /// For each of [count] members the number of its group. The file has the size of each group.
  static Uint16List _groups(_Reader reader, int groups, int count) {
    final result = Uint16List(count);
    var next = 0;
    for (var group = 0; group < groups; group++) {
      final end = next + reader.number();
      result.fillRange(next, end, group);
      next = end;
    }
    return result;
  }

  int get _firstTown => _countryCount + _regionCount;

  /// The number of the nearest town, `null` if none is within [townDistance] (`AUT-26`).
  int? nearestTown(double latitude, double longitude) {
    const reach = townDistance / metresPerDegree;
    var (low, high) = (0, townCount);
    while (low < high) {
      final middle = (low + high) >> 1;
      _latitudes[_bySouth[middle]] < latitude - reach ? low = middle + 1 : high = middle;
    }
    // Most towns at this latitude are far away, which is quickly seen.
    final width = reach / math.max(0.01, math.cos((latitude.abs() + reach) * math.pi / 180));
    int? nearest;
    var distance = townDistance;
    for (var i = low; i < townCount && _latitudes[_bySouth[i]] <= latitude + reach; i++) {
      final town = _bySouth[i];
      final aside = (_longitudes[town] - longitude).abs();
      if (aside > width && 360 - aside > width) continue;
      final next = distanceBetween(latitude, longitude, _latitudes[town], _longitudes[town]);
      if (next <= distance) (nearest, distance) = (town, next);
    }
    return nearest;
  }

  String? _nameOf(int place, String? language) {
    String? named(String language) => switch (_names[language]?.at(place)) {
      null || '' => null,
      final name => name,
    };
    final traditional = language == 'zh-Hant' ? named('zh-Hans') : null;
    return (language == null ? null : named(language)) ?? traditional ?? named('');
  }

  /// The English name if it differs from the main one.
  String? _name(int place, String? language) =>
      language == null || language == 'en' ? _nameOf(place, 'en') : _nameOf(place, language);

  /// The names of the [town] with this number and of what it lies in. [language] is one of [languages] or `null`.
  PlaceNames namesOfTown(int town, String? language) {
    final region = _regionOfTown[RangeError.checkValidIndex(town, _regionOfTown)];
    return PlaceNames(
      town: _name(_firstTown + town, language),
      region: _name(_countryCount + region, language),
      country: _name(_countryOfRegion[region], language),
    );
  }

  PlaceHit _hitOf(int place, String? language) {
    if (place >= _firstTown) {
      final town = place - _firstTown;
      // A large town fills more of the map.
      final radius = 1500 + math.sqrt(unpackPopulation(_populations[place])) * 7;
      return PlaceHit(
        names: namesOfTown(town, language),
        area: areaAround(_latitudes[town], _longitudes[town], radius),
      );
    }
    final isRegion = place >= _countryCount;
    return PlaceHit(
      names: PlaceNames(
        region: isRegion ? _name(place, language) : null,
        country: _name(isRegion ? _countryOfRegion[place - _countryCount] : place, language),
      ),
      area: _areas[place],
    );
  }

  /// The places called [text], at most [limit] (`MAP-13` to `MAP-16`). A region or country may follow the name.
  List<PlaceHit> search(String text, {required String? language, required int limit}) {
    final parts = [
      for (final part in text.split(RegExp('[,;،、，]')))
        if (foldText(part) case final folded when folded.isNotEmpty) folded,
    ];
    if (parts.isEmpty) return const [];
    var found = _find(parts.first, parts.sublist(1));
    if (found.isEmpty && parts.length == 1) {
      // `Paris France`
      final words = parts.first.split(' ');
      for (var end = words.length - 1; end > 0 && found.isEmpty; end--) {
        found = _find(words.sublist(0, end).join(' '), [words.sublist(end).join(' ')]);
      }
    }
    return [for (final place in found.take(limit)) _hitOf(place, language)];
  }

  List<int> _find(String name, List<String> within) {
    final ranks = _ranksOf(name);
    // `USA`. Codes of two letters are the beginning of too many names.
    if (name.length == 3) {
      final country = _countryCodes.indexWhere((codes) => codes.contains(name.toUpperCase()));
      if (country >= 0) ranks[country] = 0;
    }
    for (final outer in within) {
      final allowed = _outerPlaces(outer);
      ranks.removeWhere((place, _) => !_isIn(place, allowed));
    }
    final places = ranks.keys.toList()
      ..sort((a, b) {
        final byRank = (ranks[a] ?? 0).compareTo(ranks[b] ?? 0);
        if (byRank != 0) return byRank;
        final bySize = _populations[b].compareTo(_populations[a]);
        return bySize != 0 ? bySize : a.compareTo(b);
      });
    return places;
  }

  /// How well each place fits [name]: 0 is the exact name, 1 one that starts with it, 2 one with a word that does.
  Map<int, int> _ranksOf(String name) {
    final ranks = <int, int>{};
    for (final text in _searchTexts) {
      text.find(name, (place, rank) {
        if ((ranks[place] ?? 3) > rank) ranks[place] = rank;
      });
    }
    return ranks;
  }

  /// The countries and regions meant by [name], which may be a code (`MAP-15`).
  Set<int> _outerPlaces(String name) {
    final code = name.toUpperCase();
    return {
      for (final MapEntry(key: place, value: rank) in _ranksOf(name).entries)
        if (place < _firstTown && rank < 2) place,
      for (final (place, codes) in _countryCodes.indexed)
        if (codes.contains(code)) place,
      for (final (region, other) in _regionCodes.indexed)
        if (other == code) _countryCount + region,
    };
  }

  bool _isIn(int place, Set<int> outer) {
    if (place < _countryCount) return false;
    final isTown = place >= _firstTown;
    final region = isTown ? _regionOfTown[place - _firstTown] : place - _countryCount;
    return outer.contains(_countryOfRegion[region]) || isTown && outer.contains(_countryCount + region);
  }
}

/// Reads the parts of the file one after another.
class _Reader {
  _Reader(this._bytes);

  final Uint8List _bytes;
  late final _data = ByteData.sublistView(_bytes);
  int _at = 0;

  Uint8List bytes(int length) {
    final part = Uint8List.sublistView(_bytes, _at, _at + length);
    _at += length;
    return part;
  }

  String mark() => latin1.decode(bytes(placeFileMark.length));

  int number() {
    final value = _data.getUint32(_at, Endian.little);
    _at += 4;
    return value;
  }

  Uint8List block() => bytes(number());

  String text() => utf8.decode(block());

  Float64List degrees(int count, int limit) {
    final (high, middle, low) = (bytes(count), bytes(count), bytes(count));
    final result = Float64List(count);
    for (var i = 0; i < count; i++) {
      result[i] = (high[i] << 16 | middle[i] << 8 | low[i]) / degreeParts - limit;
    }
    return result;
  }

  List<PhotoArea> areas(int count) {
    final (south, north) = (degrees(count, 90), degrees(count, 90));
    final (west, east) = (degrees(count, 180), degrees(count, 180));
    return [for (var i = 0; i < count; i++) PhotoArea(south: south[i], north: north[i], west: west[i], east: east[i])];
  }
}

/// The names of all places in one language, one in each line.
class _NameColumn {
  _NameColumn(this._bytes);

  final Uint8List _bytes;

  late final Uint32List _starts = () {
    final starts = [0];
    for (var i = 0; i < _bytes.length; i++) {
      if (_bytes[i] == 10) starts.add(i + 1);
    }
    return Uint32List.fromList(starts);
  }();

  String at(int place) => utf8.decode(Uint8List.sublistView(_bytes, _starts[place], _starts[place + 1] - 1));

  Iterable<String> get lines => const LineSplitter().convert(utf8.decode(_bytes));
}

/// The names of one language as [foldText] makes them, each between two line ends.
class _SearchText {
  _SearchText(_NameColumn column, int count) {
    final text = StringBuffer('\n');
    final (starts, places) = (Uint32List(count), Uint32List(count));
    var (used, place) = (0, 0);
    for (final line in column.lines) {
      final name = line.isEmpty ? '' : foldText(line);
      if (name.isNotEmpty) {
        starts[used] = text.length;
        places[used++] = place;
        text
          ..write(name)
          ..write('\n');
      }
      place++;
    }
    _text = text.toString();
    _starts = starts.sublist(0, used);
    _places = places.sublist(0, used);
  }

  late final String _text;
  late final Uint32List _starts;
  late final Uint32List _places;

  int _placeAt(int offset) {
    var (low, high) = (0, _starts.length - 1);
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      _starts[middle] <= offset ? low = middle : high = middle - 1;
    }
    return _places[low];
  }

  void find(String name, void Function(int place, int rank) onFound) {
    for (final (before, isStart) in const [('\n', true), (' ', false)]) {
      final wanted = '$before$name';
      for (var at = _text.indexOf(wanted); at >= 0; at = _text.indexOf(wanted, at + 1)) {
        final isExact = isStart && _text.codeUnitAt(at + wanted.length) == 10;
        onFound(_placeAt(at + 1), isExact ? 0 : (isStart ? 1 : 2));
      }
    }
  }
}
