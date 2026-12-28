import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/address_service.dart';
import 'package:simplyphoto/platform/background_work.dart';
import 'package:simplyphoto/platform/device_service.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/photo_recognizer.dart';
import 'package:simplyphoto/platform/pinning_service.dart';
import 'package:simplyphoto/platform/task_notice.dart';

import 'channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PRM-1 reads the permissions and refuses an answer of another form', () async {
    Object? answer = {
      'sdk': 36,
      'storage': false,
      'images': true,
      'videos': false,
      'selectedOnly': true,
      'allFiles': true,
    };
    final calls = mockChannel('simplyphoto/access', (_) => answer);
    const service = AndroidAccessService();
    final state = await service.state();
    expect((state.sdk, state.storage, state.images, state.videos), (36, false, true, false));
    expect((state.selectedOnly, state.allFiles), (true, true));
    await service.requestMedia();
    await service.openAllFiles();
    expect([for (final (method, _) in calls) method], ['state', 'requestMedia', 'openAllFiles']);
    answer = {'sdk': 36};
    await expectLater(service.state(), throwsFormatException);
  });

  test('AUT-18 reads the state of the device and refuses one of another form', () async {
    Object? answer = {'battery': 55, 'charging': true, 'warm': false, 'restricted': true};
    final calls = mockChannel('simplyphoto/device', (call) => call.method == 'state' ? answer : null);
    const service = AndroidDeviceService();
    final state = await service.state();
    expect((state.battery, state.isCharging, state.isWarm, state.isBackgroundRestricted), (55, true, false, true));
    await service.openBatterySettings();
    expect(calls.last.$1, 'openBatterySettings');
    answer = null;
    await expectLater(service.state(), throwsFormatException);
  });

  test('MAP-19 tells what is known about the position', () async {
    mockEvents('simplyphoto/location', [
      'searching',
      'refused',
      'off',
      [1.5, 2.5],
    ]);
    final states = await const AndroidLocationService().follow().toList();
    expect(states, [isA<LocationSearching>(), isA<LocationRefused>(), isA<LocationOff>(), isA<LocationFound>()]);
    final found = states.last;
    expect(found is LocationFound ? (found.latitude, found.longitude) : null, (1.5, 2.5));
  });

  test('refuses an unknown state of the location', () async {
    mockEvents('simplyphoto/location', ['lost']);
    await expectLater(const AndroidLocationService().follow(), emitsError(isFormatException));
  });

  test('AUT-1 tells a broken photo apart from a broken recognition', () async {
    final vector = Float32List.fromList([1, 2]);
    Object? Function() answer = () => vector;
    mockChannel('simplyphoto/recognition', (call) => call.method == 'look' ? answer() : null);
    const recognizer = AndroidPhotoRecognizer();
    expect(await recognizer.look('u'), vector);
    answer = () => throw PlatformException(code: 'photo', message: 'damaged');
    await expectLater(recognizer.look('u'), throwsA(isA<UnreadablePhoto>()));
    answer = () => throw PlatformException(code: 'model');
    await expectLater(recognizer.look('u'), throwsA(isA<RecognitionFailed>()));
    answer = () => null;
    await expectLater(recognizer.look('u'), throwsA(isA<RecognitionFailed>()));
    await recognizer.release();
  });

  test('AUT-13 takes the orders of the system for work in the background', () async {
    const channel = 'simplyphoto/background';
    final calls = mockChannel(channel, (_) => null);
    var stops = 0;
    const work = AndroidBackgroundWork();
    addTearDown(() => const MethodChannel(channel).setMethodCallHandler(null));
    await work.listen(onCheck: () async => true, onStop: () => stops++);
    expect(await callApp(channel, 'check'), isTrue);
    await callApp(channel, 'stop');
    expect(stops, 1);
    await expectLater(callApp(channel, 'nothing'), throwsA(isA<MissingPluginException>()));
    await work.continueWhileCharging();
    expect([for (final (method, _) in calls) method], ['ready', 'continueWhileCharging']);
  });

  test('tells whether the app is pinned', () async {
    mockEvents('simplyphoto/pinning.states', [true, false, null]);
    mockChannel('simplyphoto/pinning', (_) => true);
    const service = AndroidPinningService();
    expect(await service.states.toList(), [true, false, false]);
    expect(await service.hasGestures(), isTrue);
  });

  test('OPS-11 shows and removes the notification of a task', () async {
    mockEvents('simplyphoto/task_cancelled', [null]);
    final calls = mockChannel('simplyphoto/tasks', (_) => null);
    final notice = AndroidTaskNotice();
    await expectLater(notice.cancelled, emits(null));
    await notice.askPermission();
    await notice.show(
      const TaskNoticeText(channel: 'c', title: 't', cancel: 'x'),
      progress: '1 of 2',
      done: 1,
      total: 2,
    );
    await notice.hide();
    expect([for (final (method, _) in calls) method], ['askPermission', 'show', 'hide']);
    expect(calls[1].$2, {'channel': 'c', 'title': 't', 'cancel': 'x', 'progress': '1 of 2', 'done': 1, 'total': 2});
  });

  test('AUT-20 asks for the street at a position', () async {
    final calls = mockChannel('simplyphoto/places', (_) => 'Via Roma 12');
    expect(await const AndroidAddressService().streetAt(1, 2, language: 'it'), 'Via Roma 12');
    expect(calls.single.$2, {'latitude': 1.0, 'longitude': 2.0, 'language': 'it'});
  });
}
