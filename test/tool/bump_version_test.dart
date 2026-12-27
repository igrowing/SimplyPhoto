import 'package:flutter_test/flutter_test.dart';

import '../../tool/bump_version.dart';

void main() {
  test('a build raises the last number before the plus, a release that after it too', () {
    const pubspec = 'name: app\r\nversion: 0.1.9+7\r\nenvironment:\r\n';
    final build = raiseVersion(pubspec, isRelease: false);
    expect(build.version, '0.1.10+7');
    expect(build.pubspec, 'name: app\r\nversion: 0.1.10+7\r\nenvironment:\r\n');
    expect(raiseVersion(pubspec, isRelease: true).version, '0.1.10+8');
  });

  test('a version of another form is refused', () {
    for (final version in ['0.1.9', '0.1+7', '0.1.9.2+7']) {
      expect(() => raiseVersion('version: $version\n', isRelease: false), throwsFormatException);
    }
  });
}
