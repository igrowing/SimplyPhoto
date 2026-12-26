import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/access_controller.dart';

import '../fakes.dart';

void main() {
  late MemorySettings settings;
  var updates = 0;

  AccessController controller(FakeAccess access) =>
      AccessController(access: access, settings: settings, updateLibrary: () async => updates++);

  setUp(() {
    settings = MemorySettings();
    updates = 0;
  });

  test('2.1 the first start asks for photos, explains, then opens the page for all files', () async {
    const media = AccessState(sdk: 36, images: true, videos: true);
    final access = FakeAccess(const AccessState(sdk: 36), afterMedia: media, afterAllFiles: fullAccess);
    final tested = controller(access);
    await tested.askAtFirstStart(() async {
      access.calls.add('explain');
      return true;
    });
    expect(access.calls, ['media', 'explain', 'allFiles']);
    expect(tested.level, AccessLevel.full);
    expect(updates, greaterThan(0));
    access.calls.clear();
    await tested.askAtFirstStart(() async => true);
    expect(access.calls, isEmpty);
  });

  test('PRM-1 "Not now" does not open the system page', () async {
    final access = FakeAccess(const AccessState(sdk: 36, images: true, videos: true));
    await controller(access).ask(() async => false);
    expect(access.calls, isEmpty);
  });

  test('PRM-4 on Android 11 photos can be seen after all-files access was refused', () async {
    final access = FakeAccess(const AccessState(sdk: 30), afterMedia: const AccessState(sdk: 30, storage: true));
    final tested = controller(access);
    await tested.ask(() async => false);
    expect(access.calls, ['media']);
    expect(tested.level, AccessLevel.full);
  });

  test('PRM-3 access granted outside the app updates the library', () async {
    final access = FakeAccess(const AccessState(sdk: 36));
    final tested = controller(access);
    await tested.refresh();
    expect(tested.level, AccessLevel.none);
    access.now = fullAccess;
    await tested.refresh();
    expect(tested.level, AccessLevel.full);
    expect(updates, 2);
  });
}
