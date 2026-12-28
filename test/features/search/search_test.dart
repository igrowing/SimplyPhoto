import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/search/search_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/word_list.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late InputHistories histories;
  final opened = <int>[];
  Object? result;

  Future<void> open(WidgetTester tester, {String initial = '', Size size = const Size(400, 800)}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    opened.clear();
    result = 'open';
    photos = FakePhotos(9)
      ..words = const [
        SearchWord('cat', count: 12, isTag: false),
        SearchWord('caterpillar', count: 3, isTag: false),
        SearchWord('Pets', count: 40, isTag: true),
        SearchWord('wildcat', count: 50, isTag: false),
      ];
    histories = InputHistories(MemorySettings());
    final words = WordList(photos);
    addTearDown(words.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              Navigator.of(context)
                  .push<SearchAnswer>(
                    MaterialPageRoute(
                      builder: (_) => SearchScreen(
                        photos: photos,
                        words: words,
                        histories: histories,
                        order: SortOrder.initial,
                        initial: initial,
                        onOpen: (list, index, {required source, required order, required scope}) => opened.add(index),
                      ),
                    ),
                  )
                  .then((value) => result = value is PhotosSearched ? value.text : value),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  String typed(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller?.text ?? '';

  testWidgets('SEA-5 to SEA-7 words that start with the typed one come first, a tap completes it', (tester) async {
    await open(tester);
    await type(tester, 'pets cat');
    expect(tester.getTopLeft(find.text('caterpillar')).dy, lessThan(tester.getTopLeft(find.text('wildcat')).dy));
    await tester.tap(find.text('wildcat'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(typed(tester), 'pets wildcat ');
    expect((photos.sources.last as FilteredPhotos).filter, const PhotoFilter(words: 'pets wildcat'));
    // SEA-15
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('SEA-4 a search can be continued with another word', (tester) async {
    await open(tester, initial: 'dog');
    expect(typed(tester), 'dog ');
  });

  testWidgets('SEA-13, SEA-14, SEA-16 photos appear while typing, open in the viewer and become the result', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'dog');
    await tester.pump(const Duration(milliseconds: 200));
    expect(photos.sources, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(3)));
    expect(opened, [1]);
    await tester.tap(find.text('Search all words (2)'));
    await tester.pumpAndSettle();
    expect(result, 'dog');
    expect((await histories.of(searchHistory)).values, ['dog']);
  });

  testWidgets('SEA-18 says that nothing was found and what for', (tester) async {
    await open(tester);
    photos.filtered = [];
    await type(tester, 'zebra');
    expect(find.text('Nothing was found for “zebra”.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });

  testWidgets('SEA-17 empty text ends the search', (tester) async {
    await open(tester, initial: 'dog');
    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(result, '');
  });

  testWidgets('SEA-19, HIS-2, HIS-3 earlier searches can be chosen and deleted', (tester) async {
    await open(tester);
    for (final text in ['one', 'two', 'three']) {
      await histories.add(searchHistory, text);
    }
    await tester.tap(find.byTooltip('Earlier entries'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete this entry').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete this entry?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect((await histories.of(searchHistory)).values, hasLength(3));
    await tester.tap(find.byTooltip('Delete this entry').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect((await histories.of(searchHistory)).values, ['two', 'one']);
    await tester.tap(find.text('two'));
    await tester.pumpAndSettle();
    expect(typed(tester), 'two');
    await tester.tap(find.byTooltip('Earlier entries'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all entries'));
    await tester.pumpAndSettle();
    expect(find.text('Delete all earlier entries of this field?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect((await histories.of(searchHistory)).values, isNotEmpty);
    await tester.tap(find.text('Delete all entries'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect((await histories.of(searchHistory)).values, isEmpty);
  });

  testWidgets('SEA-13, NFR words and photos lie beside each other in landscape', (tester) async {
    await open(tester, size: const Size(900, 400));
    await type(tester, 'cat');
    expect(tester.getTopLeft(find.byKey(const ValueKey(2))).dx, greaterThan(300));
    expect(find.byType(FilledButton), findsOneWidget);
    // The words stay visible above the keyboard, whose search key takes the place of the button.
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('cat').hitTestable(), findsWidgets);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(result, 'cat');
  });
}
