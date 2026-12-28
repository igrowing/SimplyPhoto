import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/request_service.dart';

import 'channel.dart';

const _channel = 'simplyphoto/requests';

const _file = {
  'uri': 'content://a',
  'name': 'a.jpg',
  'type': 'image/jpeg',
  'size': 10,
  'volume': 'primary',
  'path': 'DCIM/a.jpg',
  'folder': false,
  'readable': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppRequest?> first(Object? message) {
    mockChannel(_channel, (_) => message);
    return AndroidRequestService().first();
  }

  test('there is no request if the user opened the app', () async {
    expect(await first(null), isNull);
    expect(await first({'action': 'open'}), isNull);
  });

  test('EXT-2 refuses a message or action it does not know', () async {
    expect(await first('view'), isA<RefusedRequest>());
    expect(await first({'action': 'destroy'}), isA<RefusedRequest>());
    expect(await first({'action': 'view'}), isA<RefusedRequest>());
    expect(
      await first({
        'action': 'view',
        'file': {'uri': 'content://a'},
      }),
      isA<RefusedRequest>(),
    );
  });

  test('reads a file to view', () async {
    final request = await first({'action': 'view', 'file': _file});
    final view = request is ViewPhoto ? request : fail('$request');
    expect(
      (view.kind, view.file.uri, view.file.path, view.file.size),
      (PhotoKind.image, 'content://a', 'DCIM/a.jpg', 10),
    );
  });

  test('reads a wish to choose photos', () async {
    final request = await first({
      'action': 'pick',
      'types': ['image/*', 4],
      'multiple': true,
    });
    final pick = request is PickPhotos ? request : fail('$request');
    expect(pick.mimeTypes, ['image/*']);
    expect(pick.isMultiple, isTrue);
  });

  test('takes requests and updates while the app runs', () async {
    mockChannel(_channel, (_) => null);
    final service = AndroidRequestService();
    final later = expectLater(service.later, emits(isA<PickPhotos>()));
    await callApp(_channel, 'request', {'action': 'pick'});
    await later;
    await expectLater(callApp(_channel, 'update'), throwsA(isA<MissingPluginException>()));
    var updates = 0;
    service.answerUpdates(() async => updates++);
    await callApp(_channel, 'update');
    expect(updates, 1);
    await expectLater(callApp(_channel, 'nothing'), throwsA(isA<MissingPluginException>()));
  });

  test('sends the answers to the other app', () async {
    final calls = mockChannel(
      _channel,
      (call) => switch (call.method) {
        'readText' => 'text',
        'updateApp' => true,
        _ => null,
      },
    );
    final service = AndroidRequestService();
    expect(await service.readText(const ForeignFile(uri: 'content://a', name: 'a')), 'text');
    await service.answerPhotos(const [PhotoAddress(uri: 'content://a', mimeType: 'image/jpeg')]);
    await service.answerPosition(const GeoPosition(1, 2));
    await service.cancel();
    await service.leave();
    expect(await service.updateApp(), isTrue);
    expect(
      [for (final (method, _) in calls) method],
      ['readText', 'answerPhotos', 'answerLink', 'cancel', 'leave', 'updateApp'],
    );
    expect(calls[1].$2, {
      'uris': ['content://a'],
    });
  });

  test('a missing answer is an error', () async {
    mockChannel(_channel, (_) => null);
    final service = AndroidRequestService();
    await expectLater(service.readText(const ForeignFile(uri: 'u', name: 'a')), throwsA(isA<PlatformException>()));
    await expectLater(service.updateApp(), throwsA(isA<PlatformException>()));
  });

  test('BAK-19 says how many photos can be handed over, and passes on other errors', () async {
    Object? details = 500;
    mockChannel(_channel, (_) => throw PlatformException(code: 'large', details: details));
    final service = AndroidRequestService();
    await expectLater(
      service.answerPhotos(const []),
      throwsA(isA<TooManyToShare>().having((e) => e.possible, 'possible', 500)),
    );
    details = null;
    await expectLater(service.answerPhotos(const []), throwsA(isA<PlatformException>()));
  });
}
