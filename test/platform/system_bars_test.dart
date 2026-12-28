import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/platform/photo_actions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('VIE-11 the app draws behind the bars, and can hide them', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final (shown, mode) in [(true, 'SystemUiMode.edgeToEdge'), (false, 'SystemUiMode.immersiveSticky')]) {
      calls.clear();
      await const AndroidPhotoActions().showSystemBars(shown: shown);
      expect((calls.single.method, calls.single.arguments), ('SystemChrome.setEnabledSystemUIMode', mode));
    }
  });
}
