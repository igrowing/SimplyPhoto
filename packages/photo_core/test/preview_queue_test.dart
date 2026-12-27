import 'dart:async';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  late PreviewQueue queue;
  late List<String> made;
  late Map<String, Completer<void>> open;

  setUp(() {
    queue = PreviewQueue(parallel: 2);
    made = [];
    open = {};
  });

  Future<String> ask(String name, {int size = 160, bool Function()? isWanted}) => queue.add(
    () async {
      made.add(name);
      await (open[name] = Completer<void>()).future;
      return name;
    },
    size: size,
    isWanted: isWanted,
  );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> finish(String name) async {
    open.remove(name)?.complete();
    await settle();
  }

  test('GAL-6 the photos in view do not wait for those that were only passed by', () async {
    var isPassing = true;
    final passed = [for (var i = 0; i < 300; i++) ask('passed $i', isWanted: () => isPassing)];
    final outcomes = [
      for (final preview in passed)
        preview.then((_) => true, onError: (Object e) => e is PreviewUnwanted ? false : throw StateError('$e')),
    ];
    await settle();
    expect(made, ['passed 0', 'passed 1']);
    isPassing = false;
    unawaited(ask('in view 0'));
    unawaited(ask('in view 1'));
    await finish('passed 0');
    await finish('passed 1');
    expect(made.skip(2), ['in view 0', 'in view 1']);
    await finish('in view 0');
    await finish('in view 1');
    expect((await outcomes.wait).where((isMade) => isMade), hasLength(2));
    expect(made, hasLength(4));
  });

  test('GAL-6 soft previews come first, then the last ones asked for, each screen from its top', () async {
    unawaited(ask('busy 0'));
    unawaited(ask('busy 1'));
    await settle();
    for (final screen in ['old', 'new']) {
      for (final photo in ['a', 'b']) {
        unawaited(ask('$screen sharp $photo', size: 640));
        unawaited(ask('$screen soft $photo'));
      }
      await settle();
    }
    while (open.isNotEmpty) {
      await finish(open.keys.first);
    }
    expect(made.skip(2), [
      for (final kind in ['soft', 'sharp'])
        for (final screen in ['new', 'old'])
          for (final photo in ['a', 'b']) '$screen $kind $photo',
    ]);
  });

  test('a preview that fails is told, and the next one starts', () async {
    final failing = queue.add<String>(() async => throw const PhotoUnavailable('test'), size: 160);
    await expectLater(failing, throwsA(isA<PhotoUnavailable>()));
    final next = [
      for (final name in ['a', 'b']) ask(name),
    ];
    await settle();
    expect(made, ['a', 'b']);
    await finish('a');
    await finish('b');
    expect(await next.wait, ['a', 'b']);
  });
}
