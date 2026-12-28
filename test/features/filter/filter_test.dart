import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/filter/day_tree_screen.dart';
import 'package:simplyphoto/features/filter/filter_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/input_histories.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late InputHistories histories;
  PlaceChoice? place;
  final saved = <PhotoFilter>[];
  Object? result;

  PhotoFilter? shownIn;
  PhotoArea? asked;

  Future<void> show(WidgetTester tester, Widget Function(BuildContext context) builder) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(500, 1500);
    addTearDown(tester.view.reset);
    result = 'open';
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              Navigator.of(context).push<Object?>(MaterialPageRoute(builder: builder)).then((value) => result = value),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    PhotoFilter initial = const PhotoFilter(),
    bool showsVideos = true,
    InputHistories? known,
  }) {
    photos = FakePhotos(9);
    histories = known ?? InputHistories(MemorySettings());
    saved.clear();
    return show(
      tester,
      (_) => FilterScreen(
        photos: photos,
        histories: histories,
        showsVideos: showsVideos,
        initial: initial,
        pickPlace: (_) async => place,
        pickDays: (_, {required byTaken}) async =>
            DayRange(from: DateTime.utc(2024, 5), to: DateTime.utc(2024, 5, byTaken ? 31 : 30)),
        pickTag: (_) async => 'Lake Como',
        pickArea: (_, area) async {
          asked = area;
          return const PhotoArea(south: 41.123456, north: 42, west: 12, east: 13);
        },
        onShowInMap: (_, filter) => shownIn = filter,
        onSave: (_, filter) async => saved.add(filter),
        onSettings: () {},
        onAbout: () {},
      ),
    );
  }

  Finder field(String label) => find.widgetWithText(TextField, label);
  String text(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller?.text ?? 'no field';

  Future<PhotoFilter?> ok(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    return result is PhotoFilter ? result! as PhotoFilter : null;
  }

  testWidgets('FIL-1, FIL-7, FIL-10 begins empty, counts while typing and returns the conditions', (tester) async {
    await open(tester);
    for (final label in ['Path or album', 'Find', 'Tags included', 'Tags excluded']) {
      expect(text(tester, label), isEmpty);
    }
    await tester.enterText(field('Find'), 'cat');
    await tester.enterText(field('Tags included'), 'Pets, Home');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('2 photos and videos'), findsOneWidget);
    expect(photos.filters.last, const PhotoFilter(words: 'cat', withTags: ['Pets', 'Home']));
    expect(await ok(tester), const PhotoFilter(words: 'cat', withTags: ['Pets', 'Home']));
    expect((await histories.of('filter.words')).values, ['cat']);
  });

  testWidgets('14.1 photos in which nothing was recognized can be chosen, and Clear ends that', (tester) async {
    await open(tester);
    await tester.tap(find.text('Nothing detected'));
    expect(await ok(tester), const PhotoFilter(isWithoutLabels: true));
    await open(tester, initial: const PhotoFilter(isWithoutLabels: true));
    expect(await ok(tester), const PhotoFilter(isWithoutLabels: true));
    await open(tester, initial: const PhotoFilter(isWithoutLabels: true));
    await tester.tap(find.text('Clear'));
    expect(await ok(tester), const PhotoFilter());
  });

  testWidgets('FIL-3 a wrong day or coordinate is named and nothing is applied', (tester) async {
    await open(tester);
    await tester.enterText(field('Taken from'), '2024-02-30');
    expect(await ok(tester), isNull);
    expect(find.textContaining('Taken from: '), findsOneWidget);
    await tester.enterText(field('Taken from'), '2024-06-01');
    await tester.enterText(field('Taken to'), '2024-05-01');
    expect(await ok(tester), isNull);
    await tester.enterText(field('Taken to'), '');
    await tester.enterText(field('Latitude from'), '95');
    expect(await ok(tester), isNull);
    expect(find.textContaining('Latitude from: '), findsOneWidget);
    // The message does not cover OK.
    expect(find.text('OK').hitTestable(), findsOneWidget);
    await tester.enterText(field('Latitude from'), '');
    expect(await ok(tester), PhotoFilter(taken: DayRange(from: DateTime.utc(2024, 6))));
  });

  testWidgets('FIL-4 Clear empties everything, Back discards', (tester) async {
    await open(tester, initial: const PhotoFilter(words: 'cat', minRating: 3, isUntagged: true));
    expect(text(tester, 'Find'), 'cat');
    await tester.tap(find.text('Clear'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(await ok(tester), const PhotoFilter());
    await open(tester, initial: const PhotoFilter(words: 'cat'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('FIL-5 a condition without a field is a card that can be removed', (tester) async {
    await open(
      tester,
      initial: const PhotoFilter(words: 'cat', kind: PhotoKind.video),
      showsVideos: false,
    );
    await tester.tap(find.descendant(of: find.byType(Card), matching: find.byIcon(Icons.close)));
    await tester.pump();
    expect(find.byType(Card), findsNothing);
    expect(await ok(tester), const PhotoFilter(words: 'cat'));
  });

  testWidgets('ALB-4 a saved album fills in its conditions, FIL-10 an album stays the chosen one', (tester) async {
    await open(tester, initial: const PhotoFilter(words: 'dog'));
    place = const ChosenFilter(PhotoFilter(withTags: ['Pets'], minRating: 4));
    await tester.tap(find.byTooltip('Select an album or folder'));
    await tester.pump();
    expect(text(tester, 'Find'), isEmpty);
    expect(text(tester, 'Tags included'), 'Pets');
    const pets = FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 5));
    place = const ChosenAlbum(pets, 'Pets');
    await tester.tap(find.byTooltip('Select an album or folder'));
    final filter = await ok(tester);
    expect((filter?.album, filter?.place), (pets, 'Pets'));
  });

  testWidgets('FIL-10 the name of a built-in album covers that album', (tester) async {
    await open(tester);
    await tester.enterText(field('Path or album'), 'all VIDEOS');
    expect((await ok(tester))?.album, const FixedAlbumId(FixedAlbum.allVideos));
  });

  testWidgets('FOL-13, TAG-17 days and tags can be picked', (tester) async {
    await open(tester);
    await tester.tap(find.byIcon(Icons.calendar_month_outlined).first);
    await tester.pump();
    expect((text(tester, 'Taken from'), text(tester, 'Taken to')), ('2024-05-01', '2024-05-31'));
    await tester.enterText(field('Tags included'), 'Pets');
    await tester.tap(find.byIcon(Icons.sell_outlined).first);
    await tester.pump();
    expect(text(tester, 'Tags included'), 'Pets, Lake Como');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('FIL-6, ALB-1 the menu saves the conditions as an album', (tester) async {
    await open(tester, initial: const PhotoFilter(words: 'cat'));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save as album'));
    await tester.pumpAndSettle();
    expect(saved, [const PhotoFilter(words: 'cat')]);
  });

  testWidgets('14.1 an area comes from the map', (tester) async {
    await open(tester, initial: const PhotoFilter(area: PhotoArea(south: 40)));
    await tester.tap(find.byTooltip('Choose an area'));
    await tester.pumpAndSettle();
    expect(asked, const PhotoArea(south: 40));
    expect((await ok(tester))?.area, const PhotoArea(south: 41.12346, north: 42, west: 12, east: 13));
  });

  testWidgets('FIL-6 the photos that fit are shown on the map', (tester) async {
    await open(tester, initial: const PhotoFilter(words: 'cat'));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show in map'));
    await tester.pumpAndSettle();
    expect(shownIn, const PhotoFilter(words: 'cat'));
  });

  testWidgets('FOL-14 the photos of a period can be shown elsewhere', (tester) async {
    photos = FakePhotos(9);
    await show(
      tester,
      (_) => DayTreeScreen(photos: photos, byTaken: false, onShowIn: (_, filter) async => shownIn = filter),
    );
    await tester.tap(find.byTooltip('Show in …').last);
    expect(
      shownIn,
      PhotoFilter(
        modified: DayRange(from: DateTime.utc(2023), to: DateTime.utc(2023, 12, 31)),
      ),
    );
  });

  testWidgets('FOL-13 the tree of days returns a year, a month or a day', (tester) async {
    Future<void> tree() async {
      photos = FakePhotos(9);
      await show(
        tester,
        (_) => DayTreeScreen(photos: photos, byTaken: true, onShowIn: (_, filter) async => shownIn = filter),
      );
    }

    await tree();
    expect(find.text('2024'), findsOneWidget);
    expect(find.text('2023'), findsOneWidget);
    expect(find.text('May'), findsNothing);
    await tester.tap(find.byTooltip('Expand').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('May'));
    await tester.pumpAndSettle();
    expect(result, DayRange(from: DateTime.utc(2024, 5), to: DateTime.utc(2024, 5, 31)));
    await tree();
    await tester.tap(find.text('2023'));
    await tester.pumpAndSettle();
    expect(result, DayRange(from: DateTime.utc(2023), to: DateTime.utc(2023, 12, 31)));
  });
}
