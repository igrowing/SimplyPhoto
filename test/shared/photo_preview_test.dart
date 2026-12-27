import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/photo_preview.dart';

import '../fakes.dart';

/// Makes one preview at a time, when the test says so.
class _SlowPhotos extends FakePhotos {
  _SlowPhotos() : super(5000);

  final _queue = PreviewQueue(parallel: 1);
  final made = <int>[];

  @override
  Future<Uint8List> preview(PhotoId id, int size, {bool Function()? isWanted}) => _queue.add(
    () async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      made.add(id.value);
      return onePixel;
    },
    size: size,
    isWanted: isWanted,
  );
}

void main() {
  testWidgets('GAL-6 after a long leap the photos in view come first, and those passed by are left out', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    final photos = _SlowPhotos();
    final list = (await photos.photos(const CameraPhotos(), SortOrder.initial));
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: GridView.builder(
          controller: scroll,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4),
          itemCount: list.length,
          itemBuilder: (context, index) => PhotoPreview(photos: photos, entry: list[index], side: 100),
        ),
      ),
    );
    for (var place = 5000.0; place <= 60000; place += 5000) {
      scroll.jumpTo(place);
      await tester.pump(const Duration(milliseconds: 16));
    }
    final before = photos.made.length;
    // More than the previews on the screen and next to it need, much less than all that were passed.
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final after = photos.made.skip(before + 1);
    expect(after, isNotEmpty);
    final first = list.ids.indexOf(after.first);
    expect(after.map(list.ids.indexOf), everyElement(inInclusiveRange(2300, 2600)), reason: 'first: $first');
    // Back at the beginning, what was left out is made after all.
    scroll.jumpTo(0);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(photos.made.map(list.ids.indexOf), containsAll([for (var i = 0; i < 32; i++) i]));
  });
}
