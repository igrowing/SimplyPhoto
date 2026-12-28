import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simplyphoto/platform/problem_source.dart';

import 'channel.dart';

const _channel = 'simplyphoto/problems';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  setUp(() async => folder = await Directory.systemTemp.createTemp('simplyphoto_test'));
  tearDown(() async => folder.delete(recursive: true));

  Map<String, Object> phone() => {
    'app': '1.0',
    'system': 'Android 16',
    'phone': 'Pixel',
    'folder': p.join(folder.path, 'reports'),
  };

  test('STA-6 writes, reads and deletes reports, and asks about the phone once', () async {
    final calls = mockChannel(_channel, (_) => phone());
    final source = AndroidProblemSource();
    expect(await source.phone(), (app: '1.0', system: 'Android 16', phone: 'Pixel'));
    expect(await source.readFiles(), isEmpty);
    await source.writeFile('a.json', 'old');
    await source.writeFile('a.json', 'new');
    await source.writeFile('b.txt', 'no report');
    expect(await source.readFiles(), {'a.json': 'new'});
    expect(File(p.join(folder.path, 'reports', 'a.json.tmp')).existsSync(), isFalse);
    await source.deleteFile('a.json');
    expect(await source.readFiles(), isEmpty);
    expect(calls, hasLength(1));
  });

  test('STA-6 reads how the app ended, and leaves out what it does not understand', () async {
    final calls = mockChannel(
      _channel,
      (_) => [
        {'time': 2000, 'kind': 'native', 'description': 'crash'},
        {'time': 3000, 'kind': 'anr'},
        {'kind': 'native'},
      ],
    );
    final exits = await AndroidProblemSource().exitsAfter(DateTime.fromMillisecondsSinceEpoch(1000));
    expect(
      [for (final exit in exits) (exit.time.millisecondsSinceEpoch, exit.isNative, exit.description, exit.trace)],
      [(2000, true, 'crash', null), (3000, false, null, null)],
    );
    expect(calls.single, ('exits', 1000));
  });

  test('refuses an answer about the phone of another form', () async {
    mockChannel(_channel, (_) => {'app': '1.0'});
    await expectLater(AndroidProblemSource().phone(), throwsFormatException);
  });
}
