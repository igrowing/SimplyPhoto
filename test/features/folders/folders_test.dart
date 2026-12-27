import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/folders/place_picker_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

import '../../fakes.dart';

void main() {
  Object? result;

  final shownIn = <PhotoFilter>[];

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(500, 1500);
    addTearDown(tester.view.reset);
    result = 'open';
    final photos = FakePhotos(9)
      ..allFolders = const [
        PhotoFolder(volume: 'primary', path: 'DCIM/Camera', count: 7),
        PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 4),
        PhotoFolder(volume: 'primary', path: 'Pictures/Pets/Birds', count: 2),
      ]
      ..saved = [
        (
          const SavedAlbum(
            id: SavedAlbumId(volume: 'primary', path: 'Pictures/Cats.spalbum'),
            filter: PhotoFilter(words: 'cat'),
            order: SortOrder.initial,
            created: 1,
          ),
          PhotoGroup.empty,
        ),
      ];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              Navigator.of(context)
                  .push<PickedPlace>(
                    MaterialPageRoute(
                      builder: (_) =>
                          PlacePickerScreen(photos: photos, onShowIn: (_, filter) async => shownIn.add(filter)),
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

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.widgetWithText(ListTile, text));
    await tester.pumpAndSettle();
  }

  Future<void> ok(WidgetTester tester) async {
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  testWidgets('FOL-2, FOL-3 one branch is open at a time, and the path goes up', (tester) async {
    await open(tester);
    await tap(tester, 'Pictures');
    expect(find.descendant(of: find.widgetWithText(ListTile, 'Pictures'), matching: find.text('6')), findsOneWidget);
    await tap(tester, 'Pets');
    expect(find.widgetWithText(ListTile, 'Birds'), findsOneWidget);
    await tap(tester, 'DCIM');
    expect(find.widgetWithText(ListTile, 'Pets'), findsNothing);
    expect(find.widgetWithText(ListTile, 'Camera'), findsOneWidget);
    await tap(tester, 'Camera');
    await tester.tap(find.widgetWithText(TextButton, 'Storage'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Camera'), findsNothing);
  });

  testWidgets('FIL-10 a folder is chosen with its subfolders or as the album alone', (tester) async {
    await open(tester);
    await tap(tester, 'Pictures');
    // It has no photos of its own.
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).onChanged, isNull);
    await tap(tester, 'Pets');
    await ok(tester);
    expect((result! as PickedFolder).folder.path, 'Pictures/Pets');
    await open(tester);
    await tap(tester, 'Pictures');
    await tap(tester, 'Pets');
    await tester.tap(find.text('With subfolders'));
    await tester.pumpAndSettle();
    await ok(tester);
    expect((result! as PickedAlbum).name, 'Pets');
  });

  testWidgets('FOL-5, ALB-4 saved and built-in albums can be chosen', (tester) async {
    await open(tester);
    await tap(tester, 'Pictures');
    await tap(tester, 'Cats');
    await ok(tester);
    expect((result! as PickedSavedAlbum).album.filter.words, 'cat');
    await open(tester);
    await tap(tester, 'All videos');
    await ok(tester);
    expect((result! as PickedAlbum).album, const FixedAlbumId(FixedAlbum.allVideos));
  });

  testWidgets('FOL-14 the photos of a folder can be shown elsewhere', (tester) async {
    await open(tester);
    await tap(tester, 'Pictures');
    await tester.tap(find.byTooltip('Show in …'));
    expect(shownIn, [const PhotoFilter(place: '/Pictures/')]);
  });
}
