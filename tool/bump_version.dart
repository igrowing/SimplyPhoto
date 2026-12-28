// Raises the version in pubspec.yaml and prints the new one. Used by ship_apk.bat.
//
//   dart tool/bump_version.dart   0.1.3+7 becomes 0.1.4+7
import 'dart:io';

final _version = RegExp(r'^version: (\d+)\.(\d+)\.(\d+)\+(\d+)[ \t]*(?=\r?$)', multiLine: true);

/// The text of [pubspec] with the next version, and that version.
///
/// The last number before `+` rises. That after `+` stays: the CI sets its own when it builds.
({String pubspec, String version}) raiseVersion(String pubspec) {
  final found = _version.firstMatch(pubspec);
  if (found == null) throw const FormatException('pubspec.yaml has no version like 0.1.3+7');
  final [major, minor, patch, build] = [
    for (final text in found.groups([1, 2, 3, 4])) int.parse(text ?? ''),
  ];
  final version = '$major.$minor.${patch + 1}+$build';
  return (pubspec: pubspec.replaceRange(found.start, found.end, 'version: $version'), version: version);
}

void main() {
  final file = File('pubspec.yaml');
  final raised = raiseVersion(file.readAsStringSync());
  file.writeAsStringSync(raised.pubspec);
  stdout.writeln(raised.version);
}
