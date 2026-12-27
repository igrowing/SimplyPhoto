import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

final _log = Logger('LicenseList');

/// Libraries and data that are no Dart packages, so that Flutter does not know their licenses (ABO-3).
const _others = {
  'maplibre_native': ['MapLibre Native'],
  'tinyclip': ['TinyCLIP'],
  'apache': ['AndroidX', 'Guava', 'Kotlin', 'LiteRT', 'Media3'],
};

/// Third-party notices of the map library.
const _mapNotices = 'packages/maplibre_native/assets/notices/NOTICES';

/// The license texts of everything in the app by the name of the package, in the order of the names.
Future<Map<String, List<LicenseEntry>>> readLicenses(AssetBundle assets) async {
  final found = <String, List<LicenseEntry>>{};
  final known = LicenseRegistry.licenses.handleError(
    // One package that cannot read its own file does not hide the others.
    (Object e, StackTrace s) => _log.warning('The licenses of a package could not be read', e, s),
  );
  await for (final entry in known) {
    for (final name in entry.packages) {
      (found[name] ??= []).add(entry);
    }
  }
  final others = [
    for (final MapEntry(:key, value: names) in _others.entries)
      LicenseEntryWithLineBreaks(names, await assets.loadString('assets/licenses/$key.txt', cache: false)),
    ...parseNotices(await assets.loadString(_mapNotices, cache: false)),
  ];
  final added = <String, List<LicenseEntry>>{};
  for (final entry in others) {
    for (final name in entry.packages) {
      if (!found.containsKey(name)) (added[name] ??= []).add(entry);
    }
  }
  found.addAll(added);
  final names = found.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return {for (final name in names) name: ?found[name]};
}

/// Reads the notices of the map library: names, one in a line, an empty line and the text, with a line of 80 dashes
/// between two of them.
///
/// maplibre_native 0.5.0 does this itself, but not with the line ends its file has.
List<LicenseEntry> parseNotices(String text) => [
  for (final part in text.replaceAll('\r\n', '\n').split('\n${'-' * 80}\n'))
    if (part.indexOf('\n\n') case final end when end > 0)
      LicenseEntryWithLineBreaks(part.substring(0, end).split('\n'), part.substring(end + 2)),
];
