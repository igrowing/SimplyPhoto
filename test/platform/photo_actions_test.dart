import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/photo_actions.dart';

import 'channel.dart';

const _channel = 'simplyphoto/actions';
const _photo = PhotoAddress(uri: 'content://a', mimeType: 'image/jpeg');
const _actions = AndroidPhotoActions();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SEL-7 shares photos with a type that fits all of them', () async {
    final calls = mockChannel(_channel, (_) => null);
    await _actions.share(const [_photo, PhotoAddress(uri: 'content://b', mimeType: 'image/png')]);
    await _actions.shareText('report', subject: 'crash');
    expect(calls.first.$2, {
      'uris': ['content://a', 'content://b'],
      'mimeType': 'image/*',
    });
    expect(calls.last.$2, {'text': 'report', 'subject': 'crash'});
  });

  test('BAK-19 says how many photos can be shared, and passes on other errors', () async {
    Object? details = 100;
    mockChannel(_channel, (_) => throw PlatformException(code: 'large', details: details));
    await expectLater(
      _actions.share(const [_photo]),
      throwsA(isA<TooManyToShare>().having((e) => e.possible, 'possible', 100)),
    );
    details = null;
    await expectLater(_actions.share(const [_photo]), throwsA(isA<PlatformException>()));
  });

  test('VID-11 reads and changes the volume of the phone', () async {
    final calls = mockChannel(_channel, (call) => call.method == 'volume' ? 0.4 : null);
    expect(await _actions.volume(), 0.4);
    await _actions.setVolume(0.7);
    expect(calls.last, ('setVolume', 0.7));
  });

  test('passes on what is asked for', () async {
    final calls = mockChannel(
      _channel,
      (call) => switch (call.method) {
        'edit' || 'hasScreenSaver' || 'hasFileManager' || 'openFolder' || 'view' => true,
        'screenSaverPhoto' => 'content://a',
        _ => null,
      },
    );
    expect(await _actions.edit(_photo), isTrue);
    expect(await _actions.hasScreenSaver(), isTrue);
    await _actions.setScreenSaver(_photo);
    expect(await _actions.screenSaverPhoto(), 'content://a');
    await _actions.clearScreenSaver();
    await _actions.setWallpaper(_photo, (left: 0, top: 0, right: 1, bottom: 1), width: 100, home: true, lock: false);
    await _actions.keepScreenOn(on: true);
    expect(await _actions.hasFileManager(), isTrue);
    expect(await _actions.openFolder(const PhotoFolder(volume: 'primary', path: 'DCIM', count: 0)), isTrue);
    expect(await _actions.openPage(Uri.parse('https://example.org/a')), isTrue);
    expect(calls.firstWhere((call) => call.$1 == 'setWallpaper').$2, {
      'uri': 'content://a',
      'mimeType': 'image/jpeg',
      'part': [0.0, 0.0, 1.0, 1.0],
      'width': 100,
      'home': true,
      'lock': false,
    });
    expect(calls.last.$2, 'https://example.org/a');
  });

  test('MAP-11 names a position with six decimals to other map apps', () async {
    final calls = mockChannel(_channel, (_) => false);
    expect(await _actions.openInMapApp(1.5, -2), isFalse);
    expect(calls.single, ('view', 'geo:1.500000,-2.000000?q=1.500000,-2.000000'));
  });

  test('a missing answer is an error, not a no', () async {
    mockChannel(_channel, (_) => null);
    final error = throwsA(isA<PlatformException>());
    await expectLater(_actions.edit(_photo), error);
    await expectLater(_actions.hasScreenSaver(), error);
    await expectLater(_actions.hasFileManager(), error);
    await expectLater(_actions.openFolder(const PhotoFolder(volume: 'primary', path: 'DCIM', count: 0)), error);
    await expectLater(_actions.openPage(Uri.parse('https://example.org')), error);
  });
}
