import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/albums/albums_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/app_settings.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late AppSettings settings;
  late AlbumsController controller;
  var mayChangeFiles = true;
  var hidden = 0;
  var searches = 0;

  setUp(() async {
    mayChangeFiles = true;
    hidden = 0;
    searches = 0;
    photos = FakePhotos(4)
      ..contents = [
        folderContent('Pictures/Friends', images: 3, time: 3000),
        folderContent('Pictures/Pets', images: 4, videos: 1, time: 5000),
        folderContent('Pictures/Pets/Birds', images: 2, time: 4000),
        folderContent('Viber/media/Viber Images', images: 1),
        folderContent('Pictures', images: 1, time: 1),
      ];
    settings = await AppSettings.load(MemorySettings());
    controller = AlbumsController(photos: photos, settings: settings);
  });

  tearDown(() => controller.dispose());

  Future<void> open(WidgetTester tester, {Size size = const Size(400, 1600), bool isStill = false}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: isStill),
          child: child ?? const SizedBox(),
        ),
        home: Scaffold(
          body: AlbumsView(
            controller: controller,
            photos: photos,
            empty: const Text('no albums'),
            openedBuilder: (context, album) => Text('photos of ${albumName(album, AppLocalizations.of(context))}'),
            askForFiles: () async => mayChangeFiles,
            onHidden: () => hidden++,
            onSearch: () => searches++,
            onSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<String> tiles(WidgetTester tester) => [
    for (final tile in tester.widgetList<AlbumTile>(find.byType(AlbumTile))) tile.album.name,
  ];

  Finder tileOf(String name) => find.widgetWithText(AlbumTile, name);

  Future<void> choose(WidgetTester tester, String album, String command) async {
    await tester.longPress(tileOf(album));
    await tester.pumpAndSettle();
    await tester.tap(find.text(command));
    await tester.pumpAndSettle();
  }

  bool isEnabled(WidgetTester tester, String command) =>
      tester.widget<ListTile>(find.ancestor(of: find.text(command), matching: find.byType(ListTile))).enabled;

  testWidgets('COL-1, COL-2, COL-4 shows both parts with square tiles that touch the edges', (tester) async {
    await open(tester);
    expect(find.text('Frequently used'), findsOneWidget);
    expect(find.text('Other albums'), findsOneWidget);
    expect(tiles(tester), ['Viber', '', '', '', 'Pets', 'Birds', 'Friends', 'Pictures']);
    expect(find.text('Everything'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(tester.getRect(find.byType(AlbumTile).at(0)).left, 0);
    expect(tester.getRect(find.byType(AlbumTile).at(1)).right, 400);
    expect(tester.getSize(find.byType(AlbumTile).at(0)), const Size(196, 196));
    expect(find.bySemanticsLabel('Pets, 5 photos and videos'), findsOneWidget);
  });

  testWidgets('COL-19 the albums are sorted, choosing the order again reverses it', (tester) async {
    await open(tester);
    Future<void> sort(String field) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sort albums by …'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(field));
      await tester.pumpAndSettle();
    }

    await sort('Name');
    expect(tiles(tester).skip(4), ['Birds', 'Friends', 'Pets', 'Pictures']);
    await sort('Name');
    expect(tiles(tester).skip(4), ['Pictures', 'Pets', 'Friends', 'Birds']);
  });

  testWidgets('COL-10 an album moves to the other part and back', (tester) async {
    await open(tester);
    await choose(tester, 'Pets', 'Move to Frequently used');
    expect(tiles(tester), ['Viber', '', '', 'Pets', '', 'Birds', 'Friends', 'Pictures']);
    await choose(tester, 'Pets', 'Exclude from Frequently used');
    await choose(tester, 'Viber', 'Exclude from Frequently used');
    expect(tiles(tester), ['', '', '', 'Pets', 'Birds', 'Friends', 'Viber', 'Pictures']);
  });

  testWidgets('COL-14 built-in albums have no menu, messengers cannot be renamed', (tester) async {
    await open(tester);
    await tester.longPress(tileOf('Everything'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
    expect(find.textContaining('This album belongs to the app.'), findsOneWidget);
    await tester.longPress(tileOf('Viber'));
    await tester.pumpAndSettle();
    expect((isEnabled(tester, 'Rename'), isEnabled(tester, 'Hide from all apps')), (false, false));
    expect(isEnabled(tester, 'Hide'), isTrue);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.longPress(tileOf('Pictures'));
    await tester.pumpAndSettle();
    expect(isEnabled(tester, 'Rename'), isFalse);
    expect(find.text('Hide from all apps'), findsNothing);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('COL-13 Hide says what it does and hides the tile at once', (tester) async {
    await open(tester);
    await choose(tester, 'Pets', 'Hide');
    expect(find.text('Pets is hidden'), findsOneWidget);
    expect(find.textContaining('Settings > Hidden albums'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tiles(tester), isNot(contains('Pets')));
    expect(tiles(tester), contains('Birds'));
    expect(hidden, 1);
    expect(photos.commands, isEmpty);
  });

  testWidgets('COL-23 Hide from all apps names the albums that vanish too', (tester) async {
    await open(tester);
    await choose(tester, 'Pets', 'Hide from all apps');
    expect(find.textContaining('hidden with it: Birds'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(photos.commands, isEmpty);
    await choose(tester, 'Pets', 'Hide from all apps');
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(photos.commands, ['hide Pictures/Pets']);
    expect([for (final folder in settings.albums.hiddenFromAll) (folder.path, folder.count)], [('Pictures/Pets', 5)]);
  });

  testWidgets('COL-23 a folder the system does not let hide is in no list', (tester) async {
    await open(tester);
    photos.refusal = const FolderException(FolderProblem.failed);
    await choose(tester, 'Friends', 'Hide from all apps');
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(find.text('The folder could not be changed.'), findsOneWidget);
    expect(settings.albums.hiddenFromAll, isEmpty);
  });

  testWidgets('COL-22 a new album has a tile at once and is kept until it is deleted', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('New album'));
    await tester.pumpAndSettle();
    photos.refusal = const FolderException(FolderProblem.exists);
    await tester.enterText(find.byType(TextField), 'Holiday');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('This name is already in use. Please choose another one.'), findsOneWidget);
    photos.refusal = null;
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(tiles(tester).skip(4).first, 'Holiday');
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(tiles(tester), contains('Holiday'));
    await choose(tester, 'Holiday', 'Delete');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(photos.commands, ['create Holiday', 'remove Pictures/Holiday']);
    expect(tiles(tester), isNot(contains('Holiday')));
  });

  testWidgets('COL-12 renames a folder; its place in Frequently used stays', (tester) async {
    await open(tester);
    await choose(tester, 'Pets', 'Move to Frequently used');
    mayChangeFiles = false;
    await choose(tester, 'Pets', 'Rename');
    expect(find.textContaining('needs access to your files'), findsOneWidget);
    mayChangeFiles = true;
    await choose(tester, 'Pets', 'Rename');
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, 'Pets');
    await tester.enterText(find.byType(TextField), 'Animals');
    photos.contents = [folderContent('Pictures/Animals', images: 5), folderContent('Pictures/Friends', images: 3)];
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(photos.commands, ['rename Pictures/Pets to Animals']);
    expect(tiles(tester), ['', 'Animals', '', 'Friends']);
  });

  testWidgets('LOK-2, COL-11 an album grows out of its tile, and the tiles keep their place', (tester) async {
    await open(tester, size: const Size(400, 500));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    final tile = tileOf('Pets');
    final place = tester.getRect(tile);
    await tester.tap(tile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(FittedBox)).width, inExclusiveRange(196, 400));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(FittedBox)), const Rect.fromLTWH(0, 0, 400, 500));
    expect(find.text('photos of Pets'), findsOneWidget);
    expect(tile, findsNothing);
    expect(controller.close(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('photos of Pets'), findsNothing);
    expect(tester.getRect(tile), place);
    expect(controller.close(), isFalse);
  });

  testWidgets('LOK-3 with less movement an album only fades in', (tester) async {
    await open(tester, isStill: true);
    await tester.tap(tileOf('Pets'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(FittedBox)), const Size(400, 1600));
    await tester.pumpAndSettle();
  });

  testWidgets('GAL-38 an opened album that became empty is closed with a message', (tester) async {
    await open(tester);
    await tester.tap(tileOf('Pets'));
    await tester.pumpAndSettle();
    photos.contents = photos.contents.sublist(0, 1);
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(find.text('photos of Pets'), findsNothing);
    expect(find.text('The album is gone or has no more photos.'), findsOneWidget);
    expect(find.text('Friends'), findsOneWidget);
  });

  testWidgets('TAB-13 the buttons hide while scrolling down and return when scrolling up', (tester) async {
    await open(tester, size: const Size(400, 500));
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: find.byTooltip('New album'), matching: find.byType(AnimatedOpacity)).first,
        )
        .opacity;
    expect(opacity(), 1);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    // The finger trembles a little as it lifts.
    final finger = await tester.startGesture(tester.getCenter(find.byType(CustomScrollView)));
    await finger.moveBy(const Offset(0, -80));
    await finger.moveBy(const Offset(0, 0.3));
    await finger.up();
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -5000));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
  });

  testWidgets('3.6 the search bar lies above the albums and scrolls with them, + is at the start', (tester) async {
    await open(tester, size: const Size(400, 500));
    final search = tester.getRect(find.text('Search'));
    expect(search.bottom, lessThan(tester.getRect(find.text('Frequently used')).top));
    final (add, more) = (tester.getRect(find.byTooltip('New album')), tester.getRect(find.byTooltip('More')));
    expect((add.left, more.right, add.top), (16, 384, more.top));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -40));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Search')).top, lessThan(search.top));
  });

  testWidgets('COL-22 without any photos an album can still be created', (tester) async {
    photos.contents = [];
    await open(tester);
    expect(find.text('no albums'), findsOneWidget);
    expect(find.byTooltip('New album'), findsOneWidget);
  });

  testWidgets('ALB-3, ALB-10, COL-13 a saved album can be renamed and deleted, but not hidden', (tester) async {
    const id = SavedAlbumId(volume: 'primary', path: 'Pictures/Cats.spalbum');
    photos.saved = [
      (
        const SavedAlbum(
          id: id,
          filter: PhotoFilter(words: 'cat'),
          order: SortOrder.initial,
          created: 1,
        ),
        PhotoGroup.empty,
      ),
    ];
    await open(tester);
    await tester.longPress(tileOf('Cats'));
    await tester.pumpAndSettle();
    expect(find.text('Hide'), findsNothing);
    expect(find.text('Hide from all apps'), findsNothing);
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Dogs');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    await choose(tester, 'Dogs', 'Delete');
    expect(find.textContaining('photos'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(photos.commands, ['rename Cats to Dogs', 'delete Dogs']);
    expect(tileOf('Dogs'), findsNothing);
  });

  testWidgets('SEA-16 the search bar opens the search', (tester) async {
    await open(tester);
    await tester.tap(find.text('Search'));
    expect(searches, 1);
  });
}
