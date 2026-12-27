import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/folders/destination_screen.dart';
import 'package:simplyphoto/features/folders/place_picker_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/folder_changes.dart';
import 'package:simplyphoto/shared/folder_commands.dart';

import '../../fakes.dart';

void main() {
  Object? result;

  final shownIn = <PhotoFilter>[];

  late FakePhotos photos;
  late FakeActions actions;
  late FakeCommands photoCommands;
  late AppSettings settings;

  setUp(() async {
    settings = await AppSettings.load(MemorySettings());
    actions = FakeActions();
    photoCommands = FakeCommands();
  });

  Future<void> open(WidgetTester tester, {Widget Function(FolderCommands commands)? screen}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(500, 1500);
    addTearDown(tester.view.reset);
    result = 'open';
    photos = FakePhotos(9)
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
    final commands = FolderCommands(
      photos: photos,
      changes: FolderChanges(photos: photos, settings: settings),
      actions: actions,
      photoCommands: photoCommands,
      askForFiles: () async => true,
      onShowIn: (_, filter) async => shownIn.add(filter),
    );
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
                      builder: (_) => screen?.call(commands) ?? PlacePickerScreen(photos: photos, commands: commands),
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

  /// Opens the menu of the row [name].
  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.longPress(find.widgetWithText(ListTile, name));
    await tester.pumpAndSettle();
  }

  Widget destination(FolderCommands commands) => DestinationScreen(
    photos: photos,
    commands: commands,
    title: 'Copy to',
    folder: const PhotoFolder(volume: 'primary', path: 'Pictures', count: 0),
  );

  testWidgets('13.2 the path of a folder is copied, and a file manager opened', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call case MethodCall(method: 'Clipboard.setData', arguments: {'text': final String text})) copied = text;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(tester);
    await openMenu(tester, 'Pictures');
    await tap(tester, 'Copy path');
    expect(copied, '/primary/Pictures');
    // The button does the same as a long press.
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tap(tester, 'Open in file manager');
    expect(actions.calls, ['folder Pictures']);
  });

  testWidgets('13.2 without a file manager there is no command for it', (tester) async {
    actions.hasOtherApp = false;
    await open(tester);
    await openMenu(tester, 'Pictures');
    expect(find.text('Copy path'), findsOneWidget);
    expect(find.text('Open in file manager'), findsNothing);
  });

  testWidgets('13.2 a folder is renamed, one of the system is not', (tester) async {
    await open(tester);
    await openMenu(tester, 'Pictures');
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Rename')).enabled, isFalse);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await openMenu(tester, 'Pets');
    await tap(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'Animals');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(photos.commands, ['rename Pictures/Pets to Animals']);
  });

  testWidgets('COL-23 a folder is hidden from all apps, after naming those below', (tester) async {
    await open(tester);
    await tap(tester, 'Pictures');
    await openMenu(tester, 'Pets');
    await tap(tester, 'Hide from all apps');
    expect(find.textContaining('Birds'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, 'Hide'));
    await tester.pumpAndSettle();
    expect(photos.commands, ['hide Pictures/Pets']);
    expect(settings.albums.hiddenFromAll.single.path, 'Pictures/Pets');
  });

  testWidgets('FOL-7 a hidden folder can be shown again in the app', (tester) async {
    const hidden = PhotoFolder(volume: 'primary', path: 'Pictures/Secret', count: 2);
    await settings.setAlbums(settings.albums.withHiddenFromAll(hidden, isHidden: true));
    await open(
      tester,
      screen: (commands) {
        photos.device = const [
          DeviceFolder(PhotoFolder(volume: 'primary', path: '', count: 0), FolderMark.visible),
          DeviceFolder(PhotoFolder(volume: 'primary', path: 'Pictures', count: 0), FolderMark.visible),
          DeviceFolder(hidden, FolderMark.hides),
        ];
        return destination(commands);
      },
    );
    await openMenu(tester, 'Secret');
    expect(find.text('Hide from all apps'), findsNothing);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Show in …')).enabled, isFalse);
    await tap(tester, 'Show again');
    expect(photos.commands, ['show Pictures/Secret']);
    expect(settings.albums.hiddenFromAll, isEmpty);
  });

  testWidgets('ALB-10 a saved album is deleted from the tree, with its photos only if wanted', (tester) async {
    await open(tester);
    photos.filtered = [1, 2];
    await tap(tester, 'Pictures');
    await openMenu(tester, 'Cats');
    expect(find.text('Copy path'), findsNothing);
    await tap(tester, 'Delete album');
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(photoCommands.calls, isEmpty);
    expect(photos.saved, isEmpty);
  });
}
