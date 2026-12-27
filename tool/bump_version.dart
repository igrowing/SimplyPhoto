// Raises the version in pubspec.yaml and prints the new one. Used by ship_apk.bat and the CI.
//
//   dart tool/bump_version.dart             0.1.3+7 becomes 0.1.4+7
//   dart tool/bump_version.dart --release   0.1.3+7 becomes 0.1.4+8, only for the release job of the CI
import 'dart:io';

final _version = RegExp(r'^version: (\d+)\.(\d+)\.(\d+)\+(\d+)[ \t]*(?=\r?$)', multiLine: true);

/// The text of [pubspec] with the next version, and that version.
///
/// The last number before `+` rises, and that after `+` too if it [isRelease].
({String pubspec, String version}) raiseVersion(String pubspec, {required bool isRelease}) {
  final found = _version.firstMatch(pubspec);
  if (found == null) throw const FormatException('pubspec.yaml has no version like 0.1.3+7');
  final [major, minor, patch, build] = [
    for (final text in found.groups([1, 2, 3, 4])) int.parse(text ?? ''),
  ];
  final version = '$major.$minor.${patch + 1}+${isRelease ? build + 1 : build}';
  return (pubspec: pubspec.replaceRange(found.start, found.end, 'version: $version'), version: version);
}

void main(List<String> arguments) {
  final isRelease = arguments.contains('--release');
  if (arguments.length > (isRelease ? 1 : 0)) throw ArgumentError.value(arguments, 'arguments', 'only --release');
  final file = File('pubspec.yaml');
  final raised = raiseVersion(file.readAsStringSync(), isRelease: isRelease);
  file.writeAsStringSync(raised.pubspec);
  stdout.writeln(raised.version);
}
