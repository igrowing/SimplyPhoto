import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/tags/tag_picker_controller.dart';
import 'package:simplyphoto/features/tags/tag_picker_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/tag_list.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late MemorySettings store;
  late MemoryFile file;
  late TagList list;
  final everywhere = <String>[];
  Object? result;

  final shownIn = <PhotoFilter>[];

  setUp(() {
    shownIn.clear();
    photos = FakePhotos(3)
      ..metadata[1] = const PhotoMetadata(tags: ['Rome', 'summer'])
      ..metadata[2] = const PhotoMetadata(tags: ['Rome', favoriteTag]);
    store = MemorySettings();
    file = MemoryFile()..text = 'Places\n  Italy\n    Rome\n    Milan\nThemes\n';
    list = TagList(photos: photos, store: store, file: file);
    everywhere.clear();
    result = 'nothing';
  });

  Future<bool> changeEverywhere(
    BuildContext context,
    List<PhotoId> ids, {
    required List<String> from,
    required String? to,
  }) async {
    everywhere.add('${ids.map((id) => id.value)} $from $to');
    return true;
  }

  Future<void> open(WidgetTester tester, {List<int> ids = const [1, 2], bool isSingle = false}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(600, 1000);
    addTearDown(tester.view.reset);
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
                      builder: (_) => isSingle
                          ? TagPickerScreen.single(
                              photos: photos,
                              list: list,
                              changeEverywhere: changeEverywhere,
                              onShowIn: (_, filter) async => shownIn.add(filter),
                            )
                          : TagPickerScreen.forPhotos(
                              photos: photos,
                              list: list,
                              changeEverywhere: changeEverywhere,
                              onShowIn: (_, filter) async => shownIn.add(filter),
                              ids: [for (final id in ids) PhotoId(id)],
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

  Finder row(String path) => find.byKey(ValueKey(path));
  Finder button(String path, IconData icon) => find.descendant(of: row(path), matching: find.byIcon(icon));

  test('TAG-11 a long press decides for the parents too, TAG-10 but only where it makes sense', () async {
    await list.open(startGroups: const [], unsorted: 'unsorted');
    final controller = TagPickerController(list: list, counts: {'Rome': 2, 'Italy': 1}, total: 2);
    addTearDown(controller.dispose);
    expect(controller.presenceOf('rome'), TagPresence.all);
    expect(controller.presenceOf('Italy'), TagPresence.some);
    expect(controller.presenceOf('Milan'), TagPresence.none);
    expect(controller.canDecide('Rome', TagDecision.add), isFalse);
    expect(controller.canDecide('Milan', TagDecision.remove), isFalse);
    controller.decide('Places/Italy/Milan', TagDecision.add, withParents: true);
    expect(controller.choice.added, ['Milan', 'Italy', 'Places']);
    controller.decide('Places/Italy/Rome', TagDecision.remove, withParents: true);
    expect(controller.choice.removed, unorderedEquals(['Rome', 'Italy']));
    expect(controller.choice.added, ['Milan', 'Places']);
    controller.decide('Places/Italy/Milan', TagDecision.add);
    expect(controller.choice.added, ['Places']);
  });

  testWidgets('TAG-10 shows whether all or only some photos have a tag', (tester) async {
    await open(tester);
    expect(find.descendant(of: row('Places/Italy/Rome'), matching: find.text('on all 2 photos')), findsOneWidget);
    expect(find.descendant(of: row('unsorted/summer'), matching: find.text('on 1 of 2 photos')), findsOneWidget);
    expect(row('favorite'), findsNothing);
    // The tag of the photos has come to the list, below its group (TAG-5).
    expect(file.text, contains('summer'));
  });

  testWidgets('TAG-14 nothing changes until OK, and rotation keeps what was decided', (tester) async {
    await open(tester);
    await tester.tap(button('Places/Italy/Milan', Icons.add_circle_outline));
    await tester.pump();
    tester.view.physicalSize = const Size(1000, 600);
    await tester.pumpAndSettle();
    expect(button('Places/Italy/Milan', Icons.add_circle), findsOneWidget);
    expect(photos.metadataChanges, isEmpty);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final choice = result! as TagChoice;
    expect((choice.added.join(), choice.removed.join()), ('Milan', ''));
  });

  testWidgets('TAG-14 Cancel discards', (tester) async {
    await open(tester);
    await tester.tap(button('Places/Italy/Milan', Icons.add_circle_outline));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('TAG-12 the text narrows the list, TAG-13 is remembered, TAG-15 a missing tag can be created', (
    tester,
  ) async {
    await open(tester, ids: [3]);
    await tester.enterText(find.byType(TextField), 'mil');
    await tester.pumpAndSettle();
    expect(row('Places/Italy/Milan'), findsOneWidget);
    expect(row('Places/Italy/Rome'), findsNothing);
    expect(store.values['tags.filter'], 'mil');
    await tester.enterText(find.byType(TextField), 'Naples');
    await tester.pumpAndSettle();
    expect(find.text('No tag contains “Naples”.'), findsOneWidget);
    await tester.tap(find.text('Create “Naples”'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(file.text, contains('Naples'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect((result! as TagChoice).added, ['Naples']);
  });

  testWidgets('TAG-17 one tap chooses a single tag', (tester) async {
    await open(tester, isSingle: true);
    expect(find.text('OK'), findsNothing);
    await tester.tap(row('Places/Italy/Rome'));
    await tester.pumpAndSettle();
    expect(result, 'Rome');
  });

  testWidgets('TAG-7 the first list has the start groups, TAG-8 a damaged one is not replaced', (tester) async {
    file.text = null;
    await open(tester, ids: [3]);
    for (final group in ['Activities', 'People', 'Places', 'Themes', 'Projects']) {
      expect(row(group), findsOneWidget);
    }
  });

  testWidgets('FOL-14 the photos with a tag can be shown elsewhere', (tester) async {
    await open(tester);
    await tester.longPress(find.text('Rome'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show in …'));
    await tester.pumpAndSettle();
    expect(shownIn, [
      const PhotoFilter(withTags: ['Rome']),
    ]);
  });
}
