import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/platform/photo_actions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<MethodCall>> callsOn(int version, {required bool shown}) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const actions = MethodChannel('simplyphoto/actions');
    final calls = <MethodCall>[];
    messenger
      ..setMockMethodCallHandler(actions, (_) async => version)
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call);
        return null;
      });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(actions, null)
        ..setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await const AndroidPhotoActions().showSystemBars(shown: shown);
    return calls;
  }

  test('VIE-11 the bars come back on Android 9 too, where Flutter ignores edgeToEdge', () async {
    final call = (await callsOn(28, shown: true)).single;
    expect(call.method, 'SystemChrome.setEnabledSystemUIOverlays');
    expect(call.arguments, ['SystemUiOverlay.top', 'SystemUiOverlay.bottom']);
  });

  test('VIE-11 newer versions draw behind the bars, and all of them can hide them', () async {
    for (final (version, shown, mode) in [
      (29, true, 'SystemUiMode.edgeToEdge'),
      (36, true, 'SystemUiMode.edgeToEdge'),
      (28, false, 'SystemUiMode.immersiveSticky'),
      (36, false, 'SystemUiMode.immersiveSticky'),
    ]) {
      final call = (await callsOn(version, shown: shown)).single;
      expect((call.method, call.arguments), ('SystemChrome.setEnabledSystemUIMode', mode));
    }
  });
}
