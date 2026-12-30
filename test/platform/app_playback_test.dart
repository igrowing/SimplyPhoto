import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/app_playback.dart';
import 'package:simplyphoto/platform/video_playback.dart';

import 'channel.dart';

const _channel = 'simplyphoto/video';
const _video = PhotoAddress(uri: 'content://old.mpeg', mimeType: 'video/mpeg');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(VideoPlayback, List<(String, Object?)>)> open() async {
    final calls = mockChannel(
      _channel,
      (call) => call.method == 'open' ? {'id': 7, 'length': 192000, 'aspect': 4 / 3, 'turns': 0} : null,
    );
    final playback = await openAnyVideo(_video);
    addTearDown(playback.close);
    return (playback, calls);
  }

  Future<void> tell(int position, {bool isPlaying = true, bool isEnded = false, bool hasFailed = false}) => callApp(
    _channel,
    'state',
    {'id': 7, 'position': position, 'playing': isPlaying, 'ended': isEnded, 'failed': hasFailed},
  );

  test('LIB-2 an MPEG-1 video is played by the decoder of the app', () async {
    final (playback, calls) = await open();
    expect((playback.length, playback.aspect), (const Duration(minutes: 3, seconds: 12), 4 / 3));
    expect(playback.buildPicture(), isA<Texture>().having((texture) => texture.textureId, 'number', 7));
    await playback.play();
    await playback.pause();
    expect('$calls', '[(open, {uri: content://old.mpeg}), (play, {id: 7}), (pause, {id: 7})]');
  });

  test('VIE-32 a clip inside a photo is opened by its place, and turned if the phone stored it on its side', () async {
    const photo = PhotoAddress(uri: 'content://photo', mimeType: 'image/jpeg');
    const clip = MotionClip(offset: 1000, length: 200);
    Map<String, Object>? answer = {'id': 8, 'length': 2000, 'aspect': 3 / 4, 'turns': 1};
    final calls = mockChannel(_channel, (call) => call.method == 'open' ? answer : null);
    final playback = await openAnyVideo(photo, clip: clip);
    addTearDown(playback.close);
    expect('$calls', '[(open, {uri: content://photo, offset: 1000, length: 200})]');
    expect(playback.buildPicture(), isA<RotatedBox>().having((box) => box.quarterTurns, 'turns', 1));
    // The photo itself is never given to the player of the system.
    answer = null;
    await expectLater(openAnyVideo(photo, clip: clip), throwsFormatException);
  });

  test('LIB-24 AVI videos are played everywhere but on the iPhone', () {
    expect(
      [
        for (final platform in TargetPlatform.values)
          if (!playsAviOn(platform)) platform,
      ],
      [TargetPlatform.iOS],
    );
  });

  test('any other video is left to the player of the system', () async {
    mockChannel(_channel, (_) => null);
    expect(await openAppVideo(_video), isNull);
  });

  test('VID-6 a file that cannot be read is an error, not another kind of video', () async {
    mockChannel(_channel, (_) => throw PlatformException(code: 'IOException'));
    await expectLater(openAnyVideo(_video), throwsA(isA<PlatformException>()));
  });

  test('VID-2 the player tells position, end and failure', () async {
    final (playback, _) = await open();
    var changes = 0;
    playback.addListener(() => changes++);
    await tell(1500);
    expect((playback.position, playback.isPlaying), (const Duration(milliseconds: 1500), true));
    await tell(192000, isPlaying: false, isEnded: true);
    expect((playback.isPlaying, playback.isEnded, playback.hasFailed), (false, true, false));
    await tell(192000, isPlaying: false, hasFailed: true);
    expect(playback.hasFailed, isTrue);
    expect(changes, 3);
  });

  test('VID-2 a second jump starts where the first one ends', () async {
    final (playback, calls) = await open();
    await playback.seek(const Duration(seconds: 10));
    expect(playback.position, const Duration(seconds: 10));
    expect('${calls.last}', '(seek, {id: 7, position: 10000})');
  });

  test('VID-9 the speed is passed on', () async {
    final (playback, calls) = await open();
    await playback.setSpeed(1.5);
    expect('${calls.last}', '(speed, {id: 7, speed: 1.5})');
  });

  test('a closed video ignores what still arrives, and is closed once', () async {
    final (playback, calls) = await open();
    await playback.close();
    await tell(1500);
    await playback.close();
    expect(calls.where((call) => call.$1 == 'close'), hasLength(1));
    expect(playback.position, Duration.zero);
  });
}
