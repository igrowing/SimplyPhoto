import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/task_queue.dart';

import '../fakes.dart';

void main() {
  const text = TaskNoticeText(channel: 'c', title: 't', cancel: 'x');
  late FakeNotice notice;
  late TaskQueue tasks;

  // Created inside each test, as its clock is not the real one.
  void create() {
    notice = FakeNotice();
    tasks = TaskQueue(notice);
  }

  Future<ChangeReport> run(int total, Duration each, {List<String>? log, String name = ''}) => tasks.run(
    text: text,
    progressOf: (done) => '$done of $total',
    total: total,
    work: ({required onProgress, required isCancelled}) async {
      log?.add('begin $name');
      var done = 0;
      while (done < total && !isCancelled()) {
        await Future<void>.delayed(each);
        onProgress(++done);
      }
      log?.add('end $name');
      return ChangeReport(done: done, total: total, failures: const []);
    },
  );

  testWidgets('OPS-11 tasks run one after another, also after one that failed', (tester) async {
    create();
    final log = <String>[];
    final failed = tasks.run(
      text: text,
      progressOf: (_) => '',
      total: 1,
      work: ({required onProgress, required isCancelled}) async => throw const FormatException('test'),
    );
    unawaited(expectLater(failed, throwsFormatException));
    unawaited(run(2, const Duration(milliseconds: 100), log: log, name: 'a'));
    unawaited(run(1, const Duration(milliseconds: 100), log: log, name: 'b'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(log, ['begin a', 'end a', 'begin b', 'end b']);
    // They were over before a notification could be read.
    expect(notice.calls, isEmpty);
  });

  testWidgets('OPS-12, OPS-13 a notification tells the progress, and its button stops the task', (tester) async {
    create();
    ChangeReport? report;
    unawaited(run(100, const Duration(milliseconds: 100)).then((value) => report = value));
    await tester.pump();
    expect(tasks.current, isNull);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tasks.current?.total, 100);
    expect(notice.calls.last, matches(RegExp(r'^1\d of 100 1\d/100$')));
    notice.cancels.add(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(report?.done, lessThan(20));
    expect(notice.calls.last, 'hide');
    expect(tasks.current, isNull);
  });

  test('GAL-12 a star changes at once and goes back if it is not saved', () async {
    final photos = FakePhotos(3);
    final stars = PhotoStars(photos);
    await stars.load();
    const id = PhotoId(1);
    final saved = Completer<void>();
    final done = stars.showWhile([id], () => saved.future, isFavourite: true);
    expect(stars.of(id).isFavourite, isTrue);
    saved.complete();
    await done;
    expect(stars.of(id).isFavourite, isFalse);

    photos.metadata[1] = const PhotoMetadata(tags: [favoriteTag, 'Rome']);
    photos.changed.add(null);
    await pumpEventQueue();
    expect((stars.of(id).isFavourite, stars.of(id).hasOtherTags), (true, true));
    // The star of a selection is filled only if all are favourites.
    expect(stars.ofAll(const [id, PhotoId(2)]).isFavourite, isFalse);
    expect(stars.ofAll(const [id]).isFavourite, isTrue);
  });
}
