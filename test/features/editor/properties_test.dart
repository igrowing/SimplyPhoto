import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/editor/properties_controller.dart';
import 'package:simplyphoto/features/editor/properties_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/input_histories.dart';

import '../../fakes.dart';

void main() {
  final first = PhotoDetails(
    folder: 'DCIM',
    name: '1.jpg',
    title: 'Old',
    taken: DateTime.utc(2020, 1, 2, 3, 4, 5),
    latitude: 41.5,
    longitude: 2.25,
    rating: 3,
    tags: const ['Rome', 'summer'],
  );
  final example = PhotoDetails(folder: 'DCIM', name: '2.jpg', taken: DateTime.utc(2020, 1, 3));

  PropertiesController controller({int count = 1}) {
    final result = PropertiesController(first: first, count: count, example: example);
    addTearDown(result.dispose);
    return result;
  }

  test('EDT-1 the fields start with the first photo, EDT-2 only changes are written', () {
    final editor = controller();
    expect(editor.date.text, '2020-01-02 03:04:05');
    expect((editor.title.field.text, editor.tags.text, editor.stars), ('Old', 'Rome, summer', 3));
    expect(editor.isChanged, isFalse);
    editor.title.field.text = 'New';
    final change = editor.change()!;
    expect(change.title?.applyTo('x'), 'New');
    expect((change.description, change.date, change.position, change.rating), (null, null, null, null));
    expect([...change.addedTags, ...change.removedTags], isEmpty);
  });

  test('EDT-3 emptied fields are erased', () {
    final editor = controller()..clear();
    final change = editor.change()!;
    expect(
      change.applyTo(PhotoMetadata(title: 'a', taken: DateTime.utc(2020), rating: 2, tags: const ['Rome'])).title,
      isNull,
    );
    expect(change.date, isA<SetDate>().having((date) => date.date, 'date', isNull));
    expect(change.position, (place: null));
    expect(change.rating, (stars: null));
    expect(change.removedTags, ['Rome', 'summer']);
  });

  test('EDT-17 another date of several photos needs its meaning', () {
    final editor = controller(count: 2)..date.text = '2020-01-02 04:04:05';
    expect(editor.asksDateMeaning, isTrue);
    expect(editor.change(), isNull);
    expect(editor.errors, {PropertyError.dateMeaning});
    editor.dateMeaning = DateMeaning.shift;
    expect(editor.change()?.date, isA<ShiftDate>());
    expect(editor.change()?.applyTo(PhotoMetadata(taken: DateTime.utc(2021))).taken, DateTime.utc(2021, 1, 1, 1));
    editor.dateMeaning = DateMeaning.same;
    expect(editor.change()?.applyTo(PhotoMetadata(taken: DateTime.utc(2021))).taken, DateTime.utc(2020, 1, 2, 4, 4, 5));
  });

  test('EDT-18 text after + is appended to the text of each photo', () {
    final editor = controller()..title.field.text = '+ more';
    expect(editor.title.isAppended, isTrue);
    expect(editor.change()?.title?.applyTo('Mine'), 'Mine more');
  });

  test('EDT-4 invalid input is refused', () {
    final editor = controller()
      ..date.text = 'yesterday'
      ..tags.text = 'a/b'
      ..latitude.text = '95'
      ..longitude.text = '';
    expect(editor.change(), isNull);
    expect(editor.errors, {PropertyError.date, PropertyError.tags, PropertyError.latitude, PropertyError.longitude});
  });

  group('screen', () {
    Object? result;
    (double, double)? opened;
    late InputHistories histories;

    setUp(() => histories = InputHistories(MemorySettings()));

    Future<void> open(WidgetTester tester, {int count = 1}) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(700, 1400);
      addTearDown(tester.view.reset);
      result = 'open';
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                Navigator.of(context)
                    .push<Object?>(
                      MaterialPageRoute(
                        builder: (_) => PropertiesScreen(
                          first: first,
                          count: count,
                          example: example,
                          histories: histories,
                          pickTag: (_) async => 'Lake Como',
                          pickTags: (_, _) async => (added: ['Milan'], removed: ['Rome']),
                          pickOnMap: (_, position) async {
                            opened = position;
                            return (43.32, 11.33);
                          },
                          pickFromPhoto: (_) async => (-1.5, -2.25),
                          onSettings: () {},
                          onAbout: () {},
                        ),
                      ),
                    )
                    .then((value) => result = value),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Finder field(String text) => find.widgetWithText(TextField, text);

    testWidgets('EDT-7, EDT-8 the position comes from the map or from another photo', (tester) async {
      await open(tester);
      await tester.enterText(field('Latitude'), '10 S');
      await tester.enterText(field('Longitude'), '20 W');
      await tester.tap(find.text('From the map'));
      await tester.pumpAndSettle();
      expect(opened, (-10.0, -20.0));
      expect(tester.widget<TextField>(field('Latitude')).controller?.text, '43.320000');
      await tester.tap(find.text('From another photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(result, isA<MetadataChange>().having((change) => change.position?.place, 'place', (-1.5, -2.25)));
    });

    testWidgets('HIS-1 the fields offer the values entered before', (tester) async {
      await open(tester);
      await tester.enterText(field('Title'), 'Two cats');
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await open(tester);
      await tester.tap(field('Title'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Earlier entries'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Two cats'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field('Title')).controller?.text, 'Two cats');
      expect((await histories.of('properties.latitude')).values, isEmpty);
    });

    testWidgets('EDT-5 Cancel asks before changes are lost', (tester) async {
      await open(tester);
      await tester.enterText(field('Title'), 'New');
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(field('Title'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('EDT-5 without changes Cancel leaves at once', (tester) async {
      await open(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('EDT-17 shows both meanings with the result for one photo', (tester) async {
      await open(tester, count: 3);
      expect(find.text('The same date for all'), findsNothing);
      await tester.enterText(field('Date taken'), '2020-01-03 03:04:05');
      await tester.pumpAndSettle();
      expect(find.text('The same date for all'), findsOneWidget);
      await tester.tap(find.textContaining('Shift all by'));
      await tester.pumpAndSettle();
      expect(find.text('Example 2.jpg: 2020-01-03 00:00:00 → 2020-01-04 00:00:00'), findsOneWidget);
    });

    testWidgets('EDT-18 offers to append and explains it', (tester) async {
      await open(tester, count: 3);
      expect(find.text('Append to the existing text'), findsNothing);
      await tester.enterText(field('Title'), 'more');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Append to the existing text'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect((result! as MetadataChange).title?.applyTo('Mine'), 'Mine more');
    });

    testWidgets('15.1 typing # puts a chosen tag into the text and the tags', (tester) async {
      await open(tester);
      tester.testTextInput.enterText('x');
      await tester.enterText(field('Title'), 'At ');
      await tester.enterText(field('Title'), 'At #');
      await tester.pumpAndSettle();
      expect(find.text('At #Lake_Como '), findsOneWidget);
      expect(find.text('Rome, summer, Lake Como'), findsOneWidget);
    });
  });
}
