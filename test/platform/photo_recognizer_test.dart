import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/photo_recognizer.dart';

import 'channel.dart';

const _channel = 'simplyphoto/recognition';
const _recognizer = AndroidPhotoRecognizer();

/// A find of the model: a face from the front.
List<double> _find(double score, double left, double top) => [
  ...[score, left, top, 100, 100],
  ...[left + 30, top + 40, left + 70, top + 40, left + 50, top + 60, left + 35, top + 80, left + 65, top + 80],
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, Object> found(List<List<double>> finds) => {
    'width': 1000,
    'height': 500,
    'faces': Float32List.fromList([for (final find in finds) ...find]),
  };

  test('PEO-5 the faces of a photo come with their place and vector', () async {
    final calls = mockChannel(
      _channel,
      (call) => call.method == 'findFaces'
          ? found([_find(0.9, 100, 100), _find(0.95, 500, 200), _find(0.6, 800, 0)])
          : Float32List.fromList([for (var i = 0; i < 256; i++) i.toDouble()]),
    );
    final faces = await _recognizer.findFaces('content://1');
    expect([for (final (name, _) in calls) name], ['findFaces', 'compareFaces']);
    final arguments = calls.last.$2! as Map<Object?, Object?>;
    expect((arguments['uri'], arguments['side']), ('content://1', 112));
    expect(arguments['places'], hasLength(12));
    expect([for (final face in faces) face.part.left], [closeTo(0.5, 1e-6), closeTo(0.1, 1e-6)]);
    expect([for (final face in faces) face.vector.first], [0, 128]);
    expect((faces.first.aspectRatio, faces.first.vector.length), (2, faceVectorLength));
  });

  test('PEO-5 without a face nothing is compared', () async {
    final calls = mockChannel(_channel, (_) => found([_find(0.5, 1, 1)]));
    expect(await _recognizer.findFaces('content://1'), isEmpty);
    expect(calls, hasLength(1));
  });

  test('AUT-15 a photo that cannot be read is no failure of the model', () async {
    var code = 'photo';
    mockChannel(_channel, (_) => throw PlatformException(code: code, message: 'IOException'));
    await expectLater(_recognizer.findFaces('content://1'), throwsA(isA<UnreadablePhoto>()));
    code = 'model';
    await expectLater(_recognizer.findFaces('content://1'), throwsA(isA<RecognitionFailed>()));
  });

  test('PEO-16 an answer that makes no sense is refused', () async {
    Object? answer = {'width': 1};
    mockChannel(_channel, (call) => call.method == 'findFaces' ? answer : Float32List(5));
    await expectLater(_recognizer.findFaces('content://1'), throwsA(isA<RecognitionFailed>()));
    answer = found([_find(0.9, 100, 100)]);
    await expectLater(_recognizer.findFaces('content://1'), throwsA(isA<RecognitionFailed>()));
  });
}
