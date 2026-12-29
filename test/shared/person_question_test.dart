import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/face_image.dart';
import 'package:simplyphoto/shared/person_question.dart';

import '../fakes.dart';

void main() {
  late FakePhotos photos;
  final question = PersonQuestion(person: 1, other: 2, faces: [fakeFace(1)], otherFaces: [fakeFace(2), fakeFace(3)]);

  setUp(() => photos = FakePhotos(3));

  Future<void> open(WidgetTester tester, {double textScale = 1, Size size = const Size(400, 800)}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child ?? const SizedBox(),
        ),
        home: Scaffold(
          body: PersonAlbum(photos: photos, person: 1, child: const Text('the photos')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('PEO-19 the question is above the photos, only if somebody resembles the person', (tester) async {
    await open(tester);
    expect(find.text('Is this the same person?'), findsNothing);
    photos.people.similar = question;
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(FaceView), findsNWidgets(3));
    expect(
      tester.getTopLeft(find.text('Is this the same person?')).dy,
      lessThan(tester.getTopLeft(find.text('the photos')).dy),
    );
  });

  testWidgets('PEO-19 the name that an album without one would get is said', (tester) async {
    photos.people.similar = question;
    await open(tester);
    expect(find.textContaining('Someone is called'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    photos.people.similar = PersonQuestion(
      person: 1,
      other: 2,
      faces: question.faces,
      otherFaces: question.otherFaces,
      otherName: 'Ann',
    );
    await open(tester);
    expect(find.textContaining('Someone is called Ann already'), findsOneWidget);
  });

  testWidgets('PEO-19 Yes joins both, No keeps them apart, and the question goes away', (tester) async {
    for (final (answer, call) in [('Yes', ('merge', '1 2')), ('No', ('keepApart', 1, 2))]) {
      photos.people.similar = question;
      await open(tester);
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
      expect(photos.people.calls.last, call);
      expect(find.text('Is this the same person?'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('PEO-19 an answer that was not saved is said, and the question stays', (tester) async {
    photos.people
      ..similar = question
      ..hasFailed = true;
    await open(tester);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Is this the same person?'), findsOneWidget);
  });

  testWidgets('NFR-20 very large text on a small screen does not overflow', (tester) async {
    photos.people.similar = question;
    await open(tester, textScale: 3, size: const Size(320, 480));
    expect(find.text('the photos'), findsOneWidget);
  });
}
