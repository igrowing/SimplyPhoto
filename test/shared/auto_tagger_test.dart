import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/auto_tagger.dart';

import '../fakes.dart';

void main() {
  late FakePhotos photos;
  late MemorySettings store;
  late AppSettings settings;
  late FakeRecognizer recognizer;
  late FakeDevice device;
  late FakeBackground background;
  late FakeNotice notice;
  var isBusy = false;

  AutoTagger create() {
    final tagger = fakeTagger(
      photos,
      settings,
      store,
      recognizer: recognizer,
      device: device,
      background: background,
      notice: notice,
      isBusy: () => isBusy,
    );
    addTearDown(tagger.dispose);
    return tagger;
  }

  Future<void> have(int count) async {
    photos = FakePhotos(count)..unlabelled = [for (var i = 1; i <= count; i++) i];
    store = MemorySettings();
    settings = await AppSettings.load(store);
    recognizer = FakeRecognizer();
    device = FakeDevice();
    background = FakeBackground();
    notice = FakeNotice();
    isBusy = false;
  }

  setUp(() => have(3));

  const onBattery = DeviceState(battery: 10, isCharging: false, isWarm: false, isBackgroundRestricted: false);
  const onCharger = DeviceState(battery: 10, isCharging: true, isWarm: false, isBackgroundRestricted: false);

  test('AUT-8 recognizes one photo after another and saves each, AUT-9 a few without a notification', () async {
    final tagger = create();
    expect((tagger.state, tagger.progress), (TaggingState.soon, null));
    await tagger.show();
    await pumpEventQueue();
    expect(photos.labels, {
      1: ['dog'],
      2: ['car'],
      3: ['dog'],
    });
    expect((tagger.state, tagger.progress?.done, tagger.progress?.total), (TaggingState.complete, 3, 3));
    expect(notice.calls, isEmpty);
    // The memory is free again.
    expect(recognizer.releases, greaterThan(0));
  });

  test('AUT-8 waits until the library was filled', () async {
    photos.isFilling = true;
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, tagger.state], [isEmpty, TaggingState.soon]);
    photos
      ..isFilling = false
      ..changed.add(null);
    await pumpEventQueue();
    expect(tagger.state, TaggingState.complete);
  });

  test('AUT-8 goes on while the library is brought up to date', () async {
    photos.isReading = true;
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, tagger.state], [hasLength(3), TaggingState.complete]);
  });

  test('AUT-8 what was recognized before an interruption is not looked at again', () async {
    final first = create();
    recognizer.before = (id) async => id == 2 ? first.stop() : null;
    await first.show();
    await pumpEventQueue();
    expect(
      [recognizer.looked, first.state],
      [
        [1, 2],
        TaggingState.soon,
      ],
    );
    recognizer
      ..before = null
      ..looked.clear();
    final next = create();
    await next.show();
    await pumpEventQueue();
    expect(
      [recognizer.looked, next.state],
      [
        [3],
        TaggingState.complete,
      ],
    );
  });

  test('AUT-10 many photos bring a notification, which counts all of them', () async {
    await have(60);
    photos.ids = [for (var i = 1; i <= 100; i++) i];
    final tagger = create();
    await tagger.show();
    await pumpEventQueue(times: 2000);
    expect(tagger.state, TaggingState.complete);
    expect((notice.calls.first, notice.calls.last), ('scanned 40/100', 'hide'));
  });

  test('AUT-10 cancelling pauses it until the app starts again, except while charging', () async {
    await have(60);
    final tagger = create();
    recognizer.before = (id) async => id == 5 ? notice.cancels.add(null) : null;
    await tagger.show();
    await pumpEventQueue(times: 500);
    expect((tagger.state, background.charging), (TaggingState.charger, 1));
    expect(recognizer.looked, hasLength(lessThan(8)));
    expect(notice.calls.last, 'hide');
    // Coming back to the app that runs is no new start.
    await tagger.show();
    await pumpEventQueue(times: 500);
    expect(tagger.state, TaggingState.charger);
    // The job in the background, first without and then with a charger.
    expect(await create().checkInBackground(), isTrue);
    device.now = onCharger;
    expect(await create().checkInBackground(), isFalse);
    expect(photos.unlabelled, isEmpty);
  });

  test('AUT-10 a new start of the app ends the pause', () async {
    store.values['labels.cancelled'] = 'true';
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect(tagger.state, TaggingState.complete);
  });

  test('AUT-11 many photos wait for the charger while the battery is low', () async {
    await have(60);
    device.now = onBattery;
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, tagger.state, background.charging], [isEmpty, TaggingState.charger, 1]);
  });

  test('AUT-11 "only when charging" takes effect at once', () async {
    final tagger = create();
    recognizer.before = (id) async => id == 1 ? await settings.setRecognizesOnlyCharging(value: true) : null;
    await tagger.show();
    await pumpEventQueue();
    expect(
      [recognizer.looked, tagger.state],
      [
        [1],
        TaggingState.charger,
      ],
    );
    device.now = onCharger;
    await settings.setRecognizesOnlyCharging(value: true);
    await pumpEventQueue();
    expect(tagger.state, TaggingState.complete);
  });

  test('AUT-12 waits while the device is warm', () async {
    device.now = const DeviceState(battery: 80, isCharging: true, isWarm: true, isBackgroundRestricted: false);
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, tagger.state], [isEmpty, TaggingState.cooling]);
  });

  test('AUT-13 the check in the background needs no app on the screen', () async {
    expect(await create().checkInBackground(), isFalse);
    expect(photos.labels, hasLength(3));
    expect(notice.calls, isEmpty);
  });

  test('AUT-14 a task of the user goes first, and keeps its notification', () async {
    await have(60);
    final tagger = create();
    recognizer.before = (id) async => id == 3 ? isBusy = true : null;
    await tagger.show();
    await pumpEventQueue();
    expect(
      [recognizer.looked, tagger.state],
      [
        [1, 2, 3],
        TaggingState.soon,
      ],
    );
    expect(notice.calls, isNot(contains('hide')));
    // The button of the notification is that of the task now.
    notice.cancels.add(null);
    await pumpEventQueue();
    expect(store.values['labels.cancelled'], 'false');
  });

  test('AUT-15 a photo that cannot be read is skipped after 3 attempts', () async {
    recognizer.unreadable = {2};
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect(
      [photos.labelFailures, tagger.state],
      [
        [2, 2, 2],
        TaggingState.complete,
      ],
    );
    expect(photos.labels.keys, [1, 3]);
  });

  test('AUT-15 after 5 failures in a row it stops for good, until the user tries again', () async {
    await have(20);
    recognizer.isBroken = true;
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, tagger.state], [hasLength(5), TaggingState.broken]);
    final next = create();
    await next.show();
    await pumpEventQueue();
    expect([recognizer.looked, next.state], [hasLength(5), TaggingState.broken]);
    recognizer.isBroken = false;
    await settings.setRecognizesPhotos(value: false);
    await pumpEventQueue();
    await settings.setRecognizesPhotos(value: true);
    await pumpEventQueue(times: 200);
    expect(next.state, TaggingState.complete);
  });

  test('AUT-10 opening the app ends an earlier cancelling, also when a check of the system came first', () async {
    await have(3);
    await store.write('labels.cancelled', 'true');
    final tagger = create();
    expect(await tagger.checkInBackground(), isTrue);
    expect([recognizer.looked, tagger.state], [isEmpty, TaggingState.charger]);
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, tagger.state], [hasLength(3), TaggingState.complete]);
  });

  test('NFR-7 a model that ends the app does so at most 5 times', () async {
    for (var start = 0; start < 7; start++) {
      final never = Completer<void>();
      recognizer.before = (_) => never.future;
      final tagger = create();
      await tagger.show();
      await pumpEventQueue();
      if (start == 5) expect(tagger.state, TaggingState.broken);
    }
    expect(recognizer.looked, hasLength(5));
  });

  test('AUT-18 says that the battery settings stop it, if there is much to do', () async {
    await have(60);
    device.now = const DeviceState(battery: 80, isCharging: false, isWarm: false, isBackgroundRestricted: true);
    final tagger = create();
    TaggingState? seen;
    recognizer.before = (_) async => seen ??= tagger.state;
    await tagger.show();
    await pumpEventQueue(times: 2000);
    expect((seen, tagger.state), (TaggingState.restricted, TaggingState.complete));
  });

  test('AUT-8 switched off, nothing is looked at', () async {
    await settings.setRecognizesPhotos(value: false);
    await settings.setGroupsFaces(value: false);
    photos.people.unseen = [1, 2, 3];
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, recognizer.searched, tagger.state], [isEmpty, isEmpty, TaggingState.off]);
  });

  test('PEO-3 one pass finds labels and faces, and the photos labelled before are scanned for faces too', () async {
    photos
      ..unlabelled = [2]
      ..people.unseen = [1, 2, 3];
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect(
      [recognizer.looked, recognizer.searched..sort()],
      [
        [2],
        [1, 2, 3],
      ],
    );
    expect(photos.people.saved, hasLength(3));
    expect(photos.people.groupings, greaterThan(0));
    expect((tagger.state, tagger.progress?.done, tagger.progress?.total), (TaggingState.complete, 3, 3));
  });

  test('PEO-1 faces and labels are switched on and off independently', () async {
    photos.people.unseen = [1, 2, 3];
    await settings.setRecognizesPhotos(value: false);
    final tagger = create();
    await tagger.show();
    await pumpEventQueue();
    expect([recognizer.looked, recognizer.searched, tagger.state], [isEmpty, hasLength(3), TaggingState.complete]);
    photos.people.unseen = [1];
    await settings.setGroupsFaces(value: false);
    await settings.setRecognizesPhotos(value: true);
    await pumpEventQueue();
    expect([recognizer.looked, recognizer.searched], [hasLength(3), hasLength(3)]);
  });

  test('PEO-3 if one model does not work, the other goes on', () async {
    await have(20);
    photos.people.unseen = [for (var i = 1; i <= 20; i++) i];
    recognizer.hasBrokenFaces = true;
    final tagger = create();
    await tagger.show();
    await pumpEventQueue(times: 500);
    expect([recognizer.searched, recognizer.looked], [hasLength(5), hasLength(20)]);
    expect((photos.labels.length, tagger.state), (20, TaggingState.broken));
    // Switching it on again is another try.
    recognizer.hasBrokenFaces = false;
    await settings.setGroupsFaces(value: false);
    await pumpEventQueue();
    expect(tagger.state, TaggingState.complete);
    await settings.setGroupsFaces(value: true);
    await pumpEventQueue(times: 500);
    expect((photos.people.saved.length, tagger.state), (20, TaggingState.complete));
  });

  test('PEO-14 other models have all photos scanned for faces again, once', () async {
    await create().show();
    await pumpEventQueue();
    await create().show();
    await pumpEventQueue();
    expect(photos.people.scans, 1);
    store.values['faces.version'] = 'old';
    await create().show();
    await pumpEventQueue();
    expect((photos.people.scans, photos.forgotten), (2, 1));
  });

  test('AUT-6 another vocabulary has all photos recognized again, once', () async {
    await create().show();
    await pumpEventQueue();
    await create().show();
    await pumpEventQueue();
    expect(photos.forgotten, 1);
    store.values['labels.version'] = 'old';
    await create().show();
    await pumpEventQueue();
    expect(photos.forgotten, 2);
  });
}
