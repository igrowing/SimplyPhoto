import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/platform/media_index.dart';

import 'channel.dart';

const _channel = 'simplyphoto/media';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const row = [7, 'primary', 'DCIM/a.jpg', false, 'image/jpeg', 10, 4, 3, 100, 100000, null, null];

  test('reads the index in pages and closes it', () async {
    final pages = [
      [row],
      <Object?>[],
    ];
    final calls = mockChannel(_channel, (call) => call.method == 'next' ? pages.removeAt(0) : null);
    final read = await AndroidMediaIndex().read(pageSize: 5).toList();
    final found = read.single.single;
    expect((found.mediaId, found.volume, found.path, found.isVideo), (7, 'primary', 'DCIM/a.jpg', false));
    expect((found.mimeType, found.size, found.width, found.height), ('image/jpeg', 10, 4, 3));
    expect((found.modified, found.taken, found.duration, found.expires), (100, 100000, null, null));
    expect([for (final (method, _) in calls) method], ['open', 'next', 'next', 'close']);
    expect(calls[1].$2, {'count': 5});
  });

  test('refuses a row of another form, and still closes the index', () async {
    final calls = mockChannel(
      _channel,
      (call) => call.method == 'next'
          ? [
              ['7', 'primary'],
            ]
          : null,
    );
    await expectLater(AndroidMediaIndex().read(pageSize: 5).toList(), throwsFormatException);
    expect(calls.last.$1, 'close');
  });

  test('passes on what is asked for', () async {
    final picture = Uint8List.fromList([1]);
    final calls = mockChannel(
      _channel,
      (call) => switch (call.method) {
        'version' => '5',
        'fingerprint' => 'abc',
        'volumes' => {'primary': '/storage'},
        'preview' || 'screenImage' || 'imagePart' || 'animation' => picture,
        'files' => [
          ['primary', 'Pictures/a.spalbum', 3],
        ],
        'hasRecycleBin' => true,
        'trash' => '/storage/.trashed-a.jpg',
        'libraryFolder' => '/library',
        'accent' => 0xff00ff00,
        _ => null,
      },
    );
    final index = AndroidMediaIndex();
    expect(await index.version(), '5');
    expect(await index.volumes(), {'primary': '/storage'});
    expect(index.uriOf(3, isVideo: false), 'content://media/external/images/media/3');
    expect(index.uriOf(3, isVideo: true), 'content://media/external/video/media/3');
    expect(await index.preview('u', isVideo: true, size: 9), picture);
    expect(await index.screenImage('u', maxWidth: 2, maxHeight: 3), picture);
    expect(await index.imagePart('u', (left: 0, top: 0, right: 1, bottom: 1), maxPixels: 4), picture);
    expect(await index.animation('u'), picture);
    expect(await index.filesNamed('.spalbum'), [(volume: 'primary', path: 'Pictures/a.spalbum', modified: 3)]);
    await index.scan(changed: ['a'], gone: ['b'], goneFiles: ['c']);
    expect(await index.hasRecycleBin(), isTrue);
    expect(await index.trash('u'), '/storage/.trashed-a.jpg');
    expect(await libraryFolder(), '/library');
    expect(await systemAccentColor(), 0xff00ff00);
    expect(calls.firstWhere((call) => call.$1 == 'scan').$2, {
      'changed': ['a'],
      'gone': ['b'],
      'goneFiles': ['c'],
    });
  });

  test('a missing answer is an error, not an empty value', () async {
    mockChannel(_channel, (_) => null);
    final index = AndroidMediaIndex();
    await expectLater(index.volumes(), throwsFormatException);
    await expectLater(index.fingerprint(), throwsFormatException);
    await expectLater(index.preview('u', isVideo: false, size: 9), throwsA(isA<PlatformException>()));
    await expectLater(index.screenImage('u', maxWidth: 2, maxHeight: 3), throwsA(isA<PlatformException>()));
    await expectLater(index.hasRecycleBin(), throwsFormatException);
    await expectLater(index.trash('u'), throwsA(isA<PlatformException>()));
    await expectLater(libraryFolder(), throwsFormatException);
  });

  test('refuses a file of another form', () async {
    mockChannel(
      _channel,
      (_) => [
        ['primary'],
      ],
    );
    await expectLater(AndroidMediaIndex().filesNamed('.spalbum'), throwsFormatException);
  });

  test('video data: values of zero are unknown, the frame rate follows from the frames', () async {
    mockChannel(
      _channel,
      (_) => {'duration': 2000, 'frames': 60, 'bitrate': 0, 'video': 'video/avc', 'sampleRate': 48000},
    );
    final data = await AndroidMediaIndex().videoData('u');
    expect(data.duration, const Duration(seconds: 2));
    expect((data.frameRate, data.bitrate, data.video, data.audio, data.sampleRate), (30.0, null, 'H.264', null, 48000));
    mockChannel(_channel, (_) => {'container': 'video/avi', 'frameRate': 29.97});
    final avi = await AndroidMediaIndex().videoData('u');
    expect((avi.container, avi.frameRate), ('AVI', 29.97));
  });

  test('reports changes of the index', () async {
    mockEvents('simplyphoto/media_changes', [null, null]);
    await expectLater(AndroidMediaIndex().changes, emitsInOrder([null, null, emitsDone]));
  });
}
