import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TestDefaultBinaryMessenger get _messenger => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Stands in for the Kotlin side of the channel [name] until the test ends. [answer] gives what it would send back.
/// Returns the calls, each as its method and arguments.
List<(String, Object?)> mockChannel(String name, Object? Function(MethodCall call) answer) {
  final channel = MethodChannel(name);
  final calls = <(String, Object?)>[];
  _messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add((call.method, call.arguments));
    return answer(call);
  });
  addTearDown(() => _messenger.setMockMethodCallHandler(channel, null));
  return calls;
}

/// Sends [events] to whoever listens to the event channel [name].
void mockEvents(String name, List<Object?> events) {
  final channel = EventChannel(name);
  _messenger.setMockStreamHandler(
    channel,
    MockStreamHandler.inline(
      onListen: (_, sink) {
        events.forEach(sink.success);
        sink.endOfStream();
      },
    ),
  );
  addTearDown(() => _messenger.setMockStreamHandler(channel, null));
}

/// Calls the app from the Kotlin side of the channel [name]. Returns what it answers, and throws what it throws.
Future<Object?> callApp(String name, String method, [Object? arguments]) async {
  const codec = StandardMethodCodec();
  ByteData? reply;
  await _messenger.handlePlatformMessage(
    name,
    codec.encodeMethodCall(MethodCall(method, arguments)),
    (data) => reply = data,
  );
  // No reply means that nothing took the call.
  final data = reply;
  return data == null ? throw MissingPluginException(method) : codec.decodeEnvelope(data);
}
