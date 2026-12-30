import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/albums/album_pager.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/albums/albums_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/face_image.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/selected_mark.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late AppSettings settings;
  late AlbumsController controller;
  late FakeCommands commands;
  var mayChangeFiles = true;
  var canSwipe = true;
  VoidCallback? hideOpened;
  var hidden = 0;
  var searches = 0;
  var slideshows = <(List<PhotoId>, SortOrder?)>[];

  setUp(() async {
    mayChangeFiles = true;
    canSwipe = true;
    hideOpened = null;
    hidden = 0;
    searches = 0;
    slideshows = [];
    commands = FakeCommands();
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
            commands: commands,
            empty: const Text('no albums'),
            openedBuilder: (context, album, {required isCurrent, required onHide}) {
              if (isCurrent) hideOpened = onHide;
              return Text('photos of ${albumName(album, AppLocalizations.of(context))}');
            },
            canSwipe: () => canSwipe,
            askForFiles: () async => mayChangeFiles,
            onHidden: () => hidden++,
            onSlideshow: (photos, order) async => slideshows.add((photos, order)),
            onSearch: () => searches++,
            onSettings: () {},
            onAbout: () {},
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

  Finder button(String label) => find.widgetWithText(ToolbarButton, label);

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String album) async {
    if (controller.selectedAlbums.any((other) => other.name == album)) return;
    await (controller.isSelecting ? tester.tap(tileOf(album)) : tester.longPress(tileOf(album)));
    await tester.pumpAndSettle();
  }

  /// Runs a command from the button that holds it on the selected albums.
  Future<void> run(WidgetTester tester, String command) async {
    await tap(tester, command.startsWith('Hide') ? button('Hide') : button('More'));
    await tap(tester, find.widgetWithText(ListTile, command));
  }

  Future<void> choose(WidgetTester tester, String album, String command) async {
    await select(tester, album);
    await run(tester, command);
  }

  bool isActive(WidgetTester tester, String label) => tester.widget<ToolbarButton>(button(label)).onPressed != null;

  /// Which of [commands] can be chosen in the sheet of the button [label].
  Future<List<String>> active(WidgetTester tester, String label, List<String> commands) async {
    await tap(tester, button(label));
    final found = [
      for (final command in commands)
        if (tester.widget<ListTile>(find.widgetWithText(ListTile, command)).enabled) command,
    ];
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    return found;
  }

  group('COL-4 a long name is shown in full,', () {
    /// The lines of [name] on its tile. The letters of the tests are as wide as high.
    Future<(List<String> lines, double size)> linesOf(WidgetTester tester, String name) async {
      photos.contents = [folderContent('Pictures/$name', images: 1)];
      await open(tester);
      final text = find.descendant(
        of: find.byWidgetPredicate((widget) => widget is AlbumTile && widget.album.name == name),
        matching: find.byWidgetPredicate((widget) => widget is RichText && widget.text.toPlainText().length >= 20),
      );
      final paragraph = tester.renderObject<RenderParagraph>(text);
      expect(paragraph.didExceedMaxLines, isFalse);
      final tile = tester.getRect(find.ancestor(of: text, matching: find.byType(AlbumTile)));
      final place = tester.getRect(text);
      expect(tile.contains(place.topLeft) && tile.contains(place.bottomRight), isTrue);
      final shown = paragraph.text.toPlainText();
      final lines = <double, String>{};
      for (var i = 0; i < shown.length; i++) {
        final box = paragraph.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1)).firstOrNull;
        if (box == null || shown[i] == '\u200B') continue;
        lines.update(box.top, (line) => line + shown[i], ifAbsent: () => shown[i]);
      }
      return (lines.values.toList(), paragraph.text.style?.fontSize ?? 0);
    }

    testWidgets('broken at the signs between its words', (tester) async {
      final (lines, size) = await linesOf(tester, 'Lake_Trip-Italy.Summer');
      expect(lines, ['Lake_', 'Trip-', 'Italy.', 'Summer']);
      expect(size, 22);
    });

    testWidgets('or at the width of the tile if there are none', (tester) async {
      final (lines, size) = await linesOf(tester, 'Grandparentsanniversary');
      expect(lines, ['Grandpa', 'rentsan', 'niversa', 'ry']);
      expect(size, 22);
    });

    testWidgets('in smaller letters if the tile is too low', (tester) async {
      final name = 'Holiday_' * 9;
      final (lines, size) = await linesOf(tester, name);
      expect(lines.join(), name);
      expect(size, inInclusiveRange(12, 21));
    });
  });

  testWidgets('COL-4, NFR-20 even the longest name with large text stays inside its tile', (tester) async {
    photos.contents = [folderContent('Pictures/${'Holiday_' * 31}', images: 1)];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('COL-1, COL-2, COL-4 shows both parts with square tiles that touch the edges', (tester) async {
    await open(tester);
    expect(find.text('Frequently used'), findsOneWidget);
    expect(find.text('Other albums'), findsOneWidget);
    expect(tiles(tester), ['Viber', '', '', '', 'Pets', 'Friends', 'Birds', 'Pictures']);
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
      await tap(tester, find.byIcon(controller.order.descending ? Icons.south : Icons.north));
      expect(find.text('Sort albums by'), findsOneWidget);
      await tap(tester, find.widgetWithText(ListTile, field));
    }

    expect(find.bySemanticsLabel('Sorted by Number, descending'), findsOneWidget);
    await sort('Name');
    expect(tiles(tester).skip(4), ['Birds', 'Friends', 'Pets', 'Pictures']);
    await sort('Name');
    expect(tiles(tester).skip(4), ['Pictures', 'Pets', 'Friends', 'Birds']);
  });

  testWidgets('COL-10 an album moves to the other part and back', (tester) async {
    await open(tester);
    await choose(tester, 'Pets', 'Move to Frequently used');
    expect(tiles(tester), ['Viber', '', '', 'Pets', '', 'Friends', 'Birds', 'Pictures']);
    await choose(tester, 'Pets', 'Exclude from Frequently used');
    await choose(tester, 'Viber', 'Exclude from Frequently used');
    expect(tiles(tester), ['', '', '', 'Pets', 'Friends', 'Birds', 'Pictures', 'Viber']);
  });

  testWidgets('COL-24 a long press starts selecting albums, as with photos', (tester) async {
    await open(tester);
    expect((isActive(tester, 'Copy/Move'), isActive(tester, 'Hide')), (false, false));
    expect(isActive(tester, 'New album'), isTrue);
    await select(tester, 'Pets');
    expect(controller.selectedCount, 1);
    expect(find.descendant(of: tileOf('Pets'), matching: find.byType(SelectedMark)), findsOneWidget);
    expect((isActive(tester, 'Copy/Move'), isActive(tester, 'Hide')), (true, true));
    // All between, then one is taken away.
    await tester.longPress(tileOf('Birds'));
    await tester.pumpAndSettle();
    expect([for (final album in controller.selectedAlbums) album.name], ['Pets', 'Friends', 'Birds']);
    await tap(tester, tileOf('Friends'));
    expect([for (final album in controller.selectedAlbums) album.name], ['Pets', 'Birds']);
    expect(controller.opened, isNull);
    await tap(tester, tileOf('Pets'));
    await tap(tester, tileOf('Birds'));
    expect(controller.isSelecting, isFalse);
    await run(tester, 'Select all');
    expect(controller.selectedCount, 8);
  });

  testWidgets('COL-14 what does not work for all selected albums is inactive', (tester) async {
    const menu = ['Rename', 'Delete', 'Move to Frequently used'];
    const hiding = ['Hide', 'Hide from all apps'];
    await open(tester);
    expect(await active(tester, 'More', [...menu, 'Settings', 'About/How-to']), ['Settings', 'About/How-to']);
    await select(tester, 'Pets');
    expect(await active(tester, 'More', menu), menu);
    expect(await active(tester, 'Hide', hiding), hiding);
    expect(await active(tester, 'Copy/Move', ['Move', 'Copy', 'Cancel']), ['Move', 'Copy', 'Cancel']);
    await select(tester, 'Friends');
    expect(await active(tester, 'More', menu), menu.skip(1));
    // A folder of the system can be copied, but not renamed or moved.
    await select(tester, 'Pictures');
    expect(await active(tester, 'Hide', hiding), ['Hide']);
    expect(await active(tester, 'Copy/Move', ['Move', 'Copy']), ['Copy']);
    await select(tester, 'Viber');
    expect(isActive(tester, 'Copy/Move'), isFalse);
    expect(await active(tester, 'More', menu.sublist(0, 2)), isEmpty);
    // The albums of the app itself.
    await select(tester, 'Everything');
    expect((isActive(tester, 'Copy/Move'), isActive(tester, 'Hide')), (false, false));
    expect(await active(tester, 'More', menu), isEmpty);
  });

  testWidgets('OPS-25, SEL-8 selected albums are copied or moved', (tester) async {
    await open(tester);
    await select(tester, 'Pets');
    await select(tester, 'Friends');
    Future<void> transfer(String kind) async {
      await tap(tester, button('Copy/Move'));
      await tap(tester, find.widgetWithText(ListTile, kind));
    }

    await transfer('Cancel');
    expect(commands.calls, isEmpty);
    expect(controller.selectedCount, 2);
    await transfer('Copy');
    expect((commands.calls.single, controller.selectedCount), ('copy albums Pets Friends', 0));
    await select(tester, 'Pets');
    await select(tester, 'Friends');
    await transfer('Move');
    expect((commands.calls.last, controller.selectedCount), ('move albums Pets Friends', 0));
  });

  testWidgets('SEA-20 the tab shows only the albums a search found, in all their parts', (tester) async {
    await open(tester);
    String nameOf(Album album) => albumName(album, AppLocalizations.of(tester.element(find.byType(AlbumsView))));
    controller.search('p', nameOf: nameOf);
    await tester.pumpAndSettle();
    expect(tiles(tester), ['', 'Pets', 'Pictures']);
    expect(controller.shownCount, 3);
    controller.search('zebra', nameOf: nameOf);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Change search'));
    expect(searches, 1);
    expect(controller.endSearch(), isTrue);
    await tester.pumpAndSettle();
    expect(tiles(tester), hasLength(8));
  });

  testWidgets('COL-13 Hide hides all selected tiles at once, says where they are, and can be undone', (tester) async {
    await open(tester);
    await select(tester, 'Pets');
    await choose(tester, 'Friends', 'Hide');
    expect(find.textContaining('2 albums are hidden in SimplyPhoto.'), findsOneWidget);
    expect(find.textContaining('Settings > Hidden albums'), findsOneWidget);
    // There is no video any more.
    expect(tiles(tester).skip(3), ['Birds', 'Pictures']);
    expect((hidden, controller.isSelecting), (1, false));
    await tap(tester, find.text('Undo'));
    expect(tiles(tester).skip(4), ['Pets', 'Friends', 'Birds', 'Pictures']);
    await choose(tester, 'Pets', 'Hide');
    expect(find.textContaining('“Pets” is hidden'), findsOneWidget);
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
    await tester.tap(find.widgetWithText(FilledButton, 'Hide'));
    await tester.pumpAndSettle();
    expect(photos.commands, ['hide Pictures/Pets']);
    expect([for (final folder in settings.albums.hiddenFromAll) (folder.path, folder.count)], [('Pictures/Pets', 5)]);
  });

  group('COL-27 Hide in the menu of an opened album', () {
    Future<void> hide(WidgetTester tester, String way) async {
      hideOpened?.call();
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(ListTile, way));
    }

    testWidgets('hides it like the button, returns to the tiles with one message, and can be undone', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Pets'));
      await hide(tester, 'Cancel');
      expect(controller.opened?.name, 'Pets');
      await hide(tester, 'Hide');
      expect((controller.opened, hidden), (null, 1));
      expect(tileOf('Pets'), findsNothing);
      expect(find.textContaining('“Pets” is hidden'), findsOneWidget);
      expect(find.textContaining('The album is gone'), findsNothing);
      await tap(tester, find.text('Undo'));
      expect(tileOf('Pets'), findsOneWidget);
      expect(controller.opened, isNull);
    });

    testWidgets('hides it from all apps after the question', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Pets'));
      await hide(tester, 'Hide from all apps');
      expect(find.textContaining('hidden with it: Birds'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Hide'));
      expect(photos.commands, ['hide Pictures/Pets']);
      expect(controller.opened, isNull);
      expect(find.textContaining('The album is gone'), findsNothing);
    });

    testWidgets('leaves it open if that fails', (tester) async {
      await open(tester);
      photos.refusal = const FolderException(FolderProblem.failed);
      await tap(tester, tileOf('Friends'));
      await hide(tester, 'Hide from all apps');
      await tap(tester, find.widgetWithText(FilledButton, 'Hide'));
      expect(find.text('The folder could not be changed.'), findsOneWidget);
      expect(controller.opened?.name, 'Friends');
      // The next time that an album vanishes by itself, the user is told.
      photos
        ..contents = photos.contents.sublist(1)
        ..changed.add(null);
      await tester.pumpAndSettle();
      expect(controller.opened, isNull);
    });

    testWidgets('PEO-23 works for the album of a person', (tester) async {
      photos.people.persons = [fakePerson(1, name: 'Ann', count: 12)];
      await open(tester, size: const Size(400, 2400));
      await tap(tester, tileOf('Ann'));
      await hide(tester, 'Hide');
      expect(photos.people.calls, [('hide', '1')]);
      expect(controller.opened, isNull);
      expect(find.textContaining('“Ann” is hidden'), findsOneWidget);
    });

    testWidgets('COL-14 is not possible for the albums of the app, and follows a swipe', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Everything'));
      expect(hideOpened, isNull);
      await tester.fling(find.byType(AlbumPager), const Offset(-200, 0), 1000);
      await tester.pumpAndSettle();
      await hide(tester, 'Hide');
      expect(find.textContaining('“Pets” is hidden'), findsOneWidget);
    });
  });

  testWidgets('COL-23 a folder the system does not let hide is in no list', (tester) async {
    await open(tester);
    photos.refusal = const FolderException(FolderProblem.failed);
    await choose(tester, 'Friends', 'Hide from all apps');
    await tester.tap(find.widgetWithText(FilledButton, 'Hide'));
    await tester.pumpAndSettle();
    expect(find.text('The folder could not be changed.'), findsOneWidget);
    expect(settings.albums.hiddenFromAll, isEmpty);
  });

  testWidgets('COL-22 a new album has a tile at once and is kept until it is deleted', (tester) async {
    await open(tester);
    await tester.tap(button('New album'));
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
    expect(tiles(tester).last, 'Holiday');
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(tiles(tester), contains('Holiday'));
    await choose(tester, 'Holiday', 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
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
    // This screen alone does not lay messages above the toolbar.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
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

  group('18.5 people', () {
    final question = PersonQuestion(person: 2, other: 1, faces: [fakeFace(1)], otherFaces: [fakeFace(2), fakeFace(3)]);

    Future<void> give(WidgetTester tester, String name) async {
      await choose(tester, tiles(tester).last, 'Rename');
      await tester.enterText(find.byType(TextField), name);
      await tap(tester, find.widgetWithText(FilledButton, 'Rename'));
    }

    testWidgets('PEO-6, PEO-8 one tile each, without a name only the number is there', (tester) async {
      photos.people.persons = [
        fakePerson(1, count: 12),
        fakePerson(2, name: 'Ann', count: 13),
        fakePerson(3, count: 4),
      ];
      await open(tester, size: const Size(400, 2400));
      expect(find.text('People'), findsOneWidget);
      expect(tiles(tester).skip(tiles(tester).length - 2), ['Ann', '']);
      final unnamed = find.byType(AlbumTile).last;
      expect(find.descendant(of: unnamed, matching: find.byType(Text)), findsOneWidget);
      expect(find.descendant(of: unnamed, matching: find.text('12')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Unnamed person, 12')), findsOneWidget);
    });

    testWidgets('PEO-6 the part is not there while it is empty', (tester) async {
      await open(tester);
      expect(find.text('People'), findsNothing);
    });

    testWidgets('PEO-9, PEO-23 of the commands only Hide, Rename, Slideshow and Show in map are active', (
      tester,
    ) async {
      photos.people.persons = [fakePerson(2, name: 'Ann')];
      await open(tester, size: const Size(400, 2400));
      await select(tester, 'Ann');
      expect([isActive(tester, 'Hide'), isActive(tester, 'Copy/Move')], [true, false]);
      await tap(tester, button('More'));
      bool isOn(String command) => tester.widget<ListTile>(find.widgetWithText(ListTile, command)).enabled;
      expect([isOn('Rename'), isOn('Slideshow'), isOn('Show in map')], everyElement(isTrue));
      expect([isOn('Delete'), isOn('Move to Frequently used')], everyElement(isFalse));
    });

    group('PEO-24 Choose face', () {
      FaceChoice choice({int? chosen}) => FaceChoice(
        faces: [for (var i = 1; i <= 4; i++) fakeFace(i)],
        chosen: chosen == null ? null : fakeFace(chosen),
      );

      Future<void> start(WidgetTester tester, FaceChoice? choice) async {
        photos.people
          ..persons = [fakePerson(7, name: 'Ann')]
          ..choice = choice;
        await open(tester, size: const Size(400, 2400));
        await choose(tester, 'Ann', 'Choose face');
      }

      // The layer that takes the tap, above what the cell shows.
      Finder cellOf(Finder content) => find.descendant(
        of: find.ancestor(of: content, matching: find.byType(Stack)).first,
        matching: find.byType(InkWell),
      );

      List<int> faces(WidgetTester tester) => [
        for (final view in tester.widgetList<FaceView>(find.byType(FaceView))) view.face.photo.id.value,
      ];

      testWidgets('shows Automatic, the chosen face and the others, and a tap takes one', (tester) async {
        await start(tester, choice(chosen: 3));
        expect(find.text('Automatic'), findsOneWidget);
        expect(faces(tester), [1, 3, 1, 2, 4]);
        expect(find.byType(SelectedMark), findsOneWidget);
        expect(
          tester.getSemantics(find.bySemanticsLabel('Photo 1 of 4')),
          isSemantics(isSelected: true, isButton: true),
        );
        await tap(tester, cellOf(find.byType(FaceView).last));
        expect(photos.people.calls, [('setMainFace', 7, 4)]);
        expect(find.text('Automatic'), findsNothing);
        expect(controller.isSelecting, isFalse);
      });

      testWidgets('Automatic is marked without a choice, and takes a choice back', (tester) async {
        await start(tester, choice());
        expect(tester.getSemantics(find.bySemanticsLabel('Automatic')), isSemantics(isSelected: true));
        await tap(tester, cellOf(find.text('Automatic')));
        expect(photos.people.calls, [('setMainFace', 7, null)]);
      });

      testWidgets('going back changes nothing, and a failure is told', (tester) async {
        await start(tester, choice());
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(photos.people.calls, isEmpty);
        await run(tester, 'Choose face');
        photos.people.hasFailed = true;
        await tap(tester, cellOf(find.byType(FaceView).last));
        expect(find.byType(SnackBar), findsOneWidget);
        expect(controller.isSelecting, isTrue);
      });

      testWidgets('faces that cannot be read are told', (tester) async {
        await start(tester, null);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);
      });
    });

    testWidgets('PEO-9 a person gets a name without access to files', (tester) async {
      photos.people.persons = [fakePerson(1)];
      mayChangeFiles = false;
      await open(tester, size: const Size(400, 2400));
      await tester.longPress(find.byType(AlbumTile).last);
      await tester.pumpAndSettle();
      await run(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'Ann');
      await tap(tester, find.widgetWithText(FilledButton, 'Rename'));
      expect(photos.people.calls, [('setName', 1, 'Ann')]);
      expect(photos.commands, isEmpty);
      expect(controller.isSelecting, isFalse);
    });

    testWidgets('PEO-10 the same name twice brings a question: No keeps both, Yes joins them', (tester) async {
      photos.people
        ..persons = [fakePerson(1, name: 'Bob'), fakePerson(2, name: 'Ann')]
        ..same = question;
      await open(tester, size: const Size(400, 2400));
      await give(tester, 'Ann');
      expect(find.text('Is this the same person?'), findsOneWidget);
      await tap(tester, find.text('No'));
      expect(photos.people.calls, [('setName', 1, 'Ann')]);
      await give(tester, 'Ann');
      await tap(tester, find.text('Yes'));
      expect(photos.people.calls.last, ('merge', '2 1'));
      expect(photos.people.calls, hasLength(2));
    });

    Future<void> selectPeople(WidgetTester tester, int count) async {
      final all = find.byType(AlbumTile);
      final first = all.evaluate().length - count;
      await tester.longPress(all.at(first));
      await tester.pumpAndSettle();
      for (var i = 1; i < count; i++) {
        await tap(tester, all.at(first + i));
      }
    }

    testWidgets('PEO-20 selected albums of a person are merged after one question', (tester) async {
      photos.people.persons = [fakePerson(1, count: 12), fakePerson(2, name: 'Ann'), fakePerson(3, count: 7)];
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 3);
      await run(tester, 'Merge');
      expect(find.text('Is this the same person?'), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);
      expect(find.widgetWithText(TextField, 'Ann'), findsOneWidget);
      final faces = find.descendant(of: find.byType(AlertDialog), matching: find.byType(FaceView));
      expect(faces, findsNWidgets(3));
      await tap(tester, find.text('Cancel'));
      expect(photos.people.calls, isEmpty);
      expect(controller.selectedCount, 3);
      await run(tester, 'Merge');
      await tap(tester, find.widgetWithText(FilledButton, 'Merge'));
      expect(photos.people.calls, [('merge', '2 1 3')]);
      expect(controller.isSelecting, isFalse);
    });

    testWidgets('PEO-20 the merged album gets the name the user enters', (tester) async {
      photos.people.persons = [fakePerson(1, count: 12), fakePerson(2, count: 7)];
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 2);
      await run(tester, 'Merge');
      await tester.enterText(find.byType(TextField), ' Ann ');
      await tap(tester, find.widgetWithText(FilledButton, 'Merge'));
      expect(photos.people.calls, [('merge', '1 2'), ('setName', 1, 'Ann')]);
    });

    testWidgets('PEO-20, PEO-10 the name of somebody else brings the question about both', (tester) async {
      photos.people
        ..persons = [fakePerson(1, count: 12), fakePerson(3, count: 7)]
        ..same = question;
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 2);
      await run(tester, 'Merge');
      await tester.enterText(find.byType(TextField), 'Ann');
      await tap(tester, find.widgetWithText(FilledButton, 'Merge'));
      expect(find.textContaining('Someone is called Ann already'), findsOneWidget);
      await tap(tester, find.text('Yes'));
      expect(photos.people.calls, [('merge', '1 3'), ('merge', '2 1')]);
    });

    testWidgets('PEO-20 the user chooses between different names', (tester) async {
      photos.people.persons = [
        fakePerson(1, name: 'Bob', count: 12),
        fakePerson(2, name: 'Ann', count: 11),
        fakePerson(3),
      ];
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 3);
      await run(tester, 'Merge');
      await tap(tester, find.widgetWithText(ActionChip, 'Bob'));
      await tap(tester, find.widgetWithText(FilledButton, 'Merge'));
      expect(photos.people.calls, [('merge', '1 2 3')]);
    });

    testWidgets('PEO-20 a name the user empties is gone', (tester) async {
      photos.people.persons = [fakePerson(1, count: 12), fakePerson(2, name: 'Ann')];
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 2);
      await run(tester, 'Merge');
      await tester.enterText(find.byType(TextField), '');
      await tap(tester, find.widgetWithText(FilledButton, 'Merge'));
      expect(photos.people.calls, [('merge', '1 2'), ('setName', 1, '')]);
    });

    testWidgets('PEO-20 a failure is said, and the albums stay selected', (tester) async {
      photos.people
        ..persons = [fakePerson(1), fakePerson(2)]
        ..hasFailed = true;
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 2);
      await run(tester, 'Merge');
      await tap(tester, find.widgetWithText(FilledButton, 'Merge'));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(controller.selectedCount, 2);
    });

    testWidgets('PEO-20 Merge is inactive for one album, and with other albums', (tester) async {
      photos.people.persons = [fakePerson(1, name: 'Ann')];
      await open(tester, size: const Size(400, 2400));
      await select(tester, 'Ann');
      expect(await active(tester, 'More', ['Merge']), isEmpty);
      await select(tester, 'Pets');
      expect(await active(tester, 'More', ['Merge']), isEmpty);
    });

    testWidgets('PEO-22 what is wrongly grouped goes at once, the photos stay, and Undo brings it back', (
      tester,
    ) async {
      photos.people.persons = [fakePerson(1, count: 12), fakePerson(3, count: 7)];
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 2);
      await run(tester, 'Wrongly grouped');
      expect(photos.people.calls, [('scatter', '1 3')]);
      expect(controller.isSelecting, isFalse);
      expect(find.text('2 albums removed from People. Your photos stay.'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      expect(photos.people.calls.last, 'gather');
      expect(photos.commands, isEmpty);
    });

    testWidgets('PEO-23 Hide works for persons, also together with a folder, and can be undone', (tester) async {
      photos.people.persons = [fakePerson(1, count: 12), fakePerson(3, count: 7)];
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 2);
      await run(tester, 'Hide');
      expect(photos.people.calls, [('hide', '1 3')]);
      expect(settings.library.hidesAlbums, isFalse);
      expect(controller.isSelecting, isFalse);
      expect(find.textContaining('2 albums are hidden'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      expect(photos.people.calls.last, ('show', '1 3'));
      await select(tester, 'Pets');
      await tap(tester, find.byType(AlbumTile).last);
      await run(tester, 'Hide');
      expect(photos.people.calls.last, ('hide', '3'));
      expect(settings.library.hiddenFolders.single.path, 'Pictures/Pets');
    });

    testWidgets('PEO-23 a failure is said, and the album stays selected', (tester) async {
      photos.people
        ..persons = [fakePerson(1)]
        ..hasFailed = true;
      await open(tester, size: const Size(400, 2400));
      await selectPeople(tester, 1);
      await run(tester, 'Hide');
      expect(find.textContaining('hidden in SimplyPhoto'), findsNothing);
      expect(controller.selectedCount, 1);
    });

    testWidgets('PEO-22 the app asks before a name goes', (tester) async {
      photos.people.persons = [fakePerson(2, name: 'Ann')];
      await open(tester, size: const Size(400, 2400));
      await choose(tester, 'Ann', 'Wrongly grouped');
      expect(find.text('Remove Ann from People?'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(photos.people.calls, isEmpty);
      await run(tester, 'Wrongly grouped');
      await tap(tester, find.widgetWithText(FilledButton, 'Wrongly grouped'));
      expect(photos.people.calls, [('scatter', '2')]);
    });

    testWidgets('PEO-22 Wrongly grouped is inactive with other albums, and a failure is said', (tester) async {
      photos.people
        ..persons = [fakePerson(1)]
        ..hasFailed = true;
      await open(tester, size: const Size(400, 2400));
      await select(tester, 'Pets');
      expect(await active(tester, 'More', ['Wrongly grouped']), isEmpty);
      await tap(tester, find.byType(AlbumTile).last);
      expect(await active(tester, 'More', ['Wrongly grouped']), isEmpty);
      await select(tester, 'Pets');
      await tap(tester, tileOf('Pets'));
      await run(tester, 'Wrongly grouped');
      expect(find.text('2 albums removed from People. Your photos stay.'), findsNothing);
      expect(controller.selectedCount, 1);
    });

    testWidgets('PEO-9 what went wrong is said', (tester) async {
      photos.people
        ..persons = [fakePerson(1, name: 'Bob')]
        ..hasFailed = true;
      await open(tester, size: const Size(400, 2400));
      await give(tester, 'Ann');
      expect(find.byType(TextField), findsOneWidget);
      expect(photos.people.calls, isEmpty);
    });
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

  group('COL-26 a sideways swipe in an opened album', () {
    // In the order shown: Viber, All photos, All videos, Everything, Pets, Friends, Birds, Pictures.
    Finder photosOf(String album) => find.text('photos of $album');

    Future<void> swipe(WidgetTester tester, double dx) async {
      await tester.fling(find.byType(AlbumPager), Offset(dx, 0), 1000);
      await tester.pumpAndSettle();
    }

    testWidgets('leads to the next and the previous one through all parts', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Viber'));
      for (final name in ['All photos', 'All videos', 'Everything', 'Pets']) {
        await swipe(tester, -200);
        expect(photosOf(name), findsOneWidget);
        expect(find.textContaining('photos of'), findsOneWidget);
      }
      await swipe(tester, 200);
      expect(photosOf('Everything'), findsOneWidget);
      // One step back to the tiles.
      expect(controller.close(), isTrue);
      await tester.pumpAndSettle();
      expect(find.textContaining('photos of'), findsNothing);
      expect(tileOf('Pets'), findsOneWidget);
    });

    testWidgets('follows the finger, and returns if it was too short', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Pets'));
      final gesture = await tester.startGesture(const Offset(300, 300));
      await gesture.moveBy(const Offset(-20, 0));
      await gesture.moveBy(const Offset(-30, 0), timeStamp: const Duration(milliseconds: 600));
      await tester.pump();
      expect(tester.getTopLeft(photosOf('Pets')).dx, -50);
      expect(tester.getTopLeft(photosOf('Friends')).dx, 350);
      await gesture.up(timeStamp: const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(photosOf('Pets')).dx, 0);
      expect(photosOf('Friends'), findsNothing);
    });

    for (final (album, dx, end) in [('Viber', 60.0, 'before the first'), ('Pictures', -60.0, 'after the last')]) {
      testWidgets('bounces $end album', (tester) async {
        await open(tester);
        await tap(tester, tileOf(album));
        await tester.fling(find.byType(AlbumPager), Offset(dx, 0), 1000);
        var farthest = 0.0;
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final place = tester.getTopLeft(photosOf(album)).dx * dx.sign;
          if (place > farthest) farthest = place;
        }
        expect(farthest, inInclusiveRange(30, 41));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(photosOf(album)).dx, 0);
        expect(controller.opened?.name, album);
      });
    }

    testWidgets('can be made again before the movement ends', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Viber'));
      for (var i = 0; i < 3; i++) {
        await tester.fling(find.byType(AlbumPager), const Offset(-200, 0), 1000);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(photosOf('Everything'), findsOneWidget);
    });

    testWidgets('does nothing while photos are selected', (tester) async {
      await open(tester);
      await tap(tester, tileOf('Pets'));
      canSwipe = false;
      await swipe(tester, -200);
      expect(photosOf('Pets'), findsOneWidget);
    });

    testWidgets('fades with less movement', (tester) async {
      await open(tester, isStill: true);
      await tap(tester, tileOf('Pets'));
      await tester.fling(find.byType(AlbumPager), const Offset(-200, 0), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(photosOf('Friends')).dx, 0);
      final fade = find.ancestor(of: photosOf('Friends'), matching: find.byType(Opacity)).first;
      expect(tester.widget<Opacity>(fade).opacity, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(fade).opacity, 1);
    });

    testWidgets('NFR-16 goes the other way in right-to-left languages', (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('he')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await open(tester);
      await tap(tester, tileOf('Pets'));
      await swipe(tester, 200);
      expect(photosOf('Friends'), findsOneWidget);
      await swipe(tester, -200);
      expect(photosOf('Pets'), findsOneWidget);
    });

    testWidgets('stays in the opened part or in the albums found, and reaches those left out for brevity', (
      tester,
    ) async {
      photos.contents = [for (var i = 1; i <= 9; i++) folderContent('Pictures/Album $i', images: i)];
      await open(tester);
      // Everything and Album 9 to 5 have a tile.
      expect(tileOf('Album 4'), findsNothing);
      await tap(tester, tileOf('Album 5'));
      await swipe(tester, -200);
      expect(photosOf('Album 4'), findsOneWidget);
      controller
        ..close()
        ..openSection(AlbumSection.other);
      await tester.pumpAndSettle();
      await tap(tester, tileOf('Everything'));
      await swipe(tester, 200);
      expect(photosOf('Everything'), findsOneWidget);
      controller
        ..close()
        ..search('Album 3', nameOf: (album) => album.name);
      await tester.pumpAndSettle();
      await tap(tester, tileOf('Album 3'));
      await swipe(tester, -200);
      expect(photosOf('Album 3'), findsOneWidget);
    });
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

  testWidgets('3.6, TAB-13 the toolbar stays, below the albums or at the right of a wide screen', (tester) async {
    await open(tester, size: const Size(400, 500));
    Rect bar() => tester.getRect(find.byType(PhotoToolbar));
    expect((bar().left, bar().right, bar().bottom), (0, 400, 500));
    expect(
      [for (final button in tester.widgetList<ToolbarButton>(find.byType(ToolbarButton))) button.label],
      ['New album', 'Search', 'Number', 'Copy/Move', 'Hide', 'More'],
    );
    final place = bar();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -5000));
    await tester.pumpAndSettle();
    expect(bar(), place);
    expect(tester.getRect(tileOf('Pictures')).bottom, place.top);
    expect(controller.isScrolled.value, isTrue);
    controller.showBeginning();
    await tester.pumpAndSettle();
    expect(controller.isScrolled.value, isFalse);
    tester.view.physicalSize = const Size(800, 380);
    await tester.pumpAndSettle();
    expect((bar().top, bar().right, bar().bottom), (0, 800, 380));
    expect(tester.getRect(find.byType(CustomScrollView)).right, bar().left);
  });

  testWidgets('COL-22 without any photos an album can still be created', (tester) async {
    photos.contents = [];
    await open(tester);
    expect(find.text('no albums'), findsOneWidget);
    expect(button('New album'), findsOneWidget);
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
    photos.filtered = [];
    await open(tester);
    await select(tester, 'Cats');
    expect((isActive(tester, 'Hide'), isActive(tester, 'Copy/Move')), (false, false));
    await run(tester, 'Rename');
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

  testWidgets('SEA-16 the button opens the search', (tester) async {
    await open(tester);
    await tester.tap(find.text('Search'));
    expect(searches, 1);
  });

  testWidgets('COL-12 a folder is deleted with its photos after a question, and can come back', (tester) async {
    await settings.setAlbums(
      settings.albums.withCreated(const PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 0), 77),
    );
    await open(tester);
    await choose(tester, 'Pets', 'Delete');
    expect(find.text('Delete “Pets”?'), findsOneWidget);
    expect(find.textContaining('4 photos go to the recycle bin.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(commands.calls, isEmpty);
    await choose(tester, 'Pets', 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(commands.calls, ['delete 1 2 3 4']);
    await commands.removal?.remove();
    expect(photos.commands, ['remove Pictures/Pets']);
    expect(settings.albums.created, isEmpty);
    await commands.removal?.undo();
    expect(settings.albums.created.single.time, 77);
  });

  testWidgets('COL-12 several albums are deleted after one question with the number of photos', (tester) async {
    await open(tester);
    await select(tester, 'Pets');
    await choose(tester, 'Birds', 'Delete');
    expect(find.text('Delete 2 albums?'), findsOneWidget);
    expect(find.textContaining('8 photos go to the recycle bin.'), findsOneWidget);
    await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect((commands.calls.single, controller.isSelecting), ('delete 1 2 3 4 1 2 3 4', false));
    // The folder in the other one goes first.
    await commands.removal?.remove();
    expect(photos.commands, ['remove Pictures/Pets/Birds', 'remove Pictures/Pets']);
  });

  testWidgets('COL-12, MAP-6 the photos of the selected albums are shown on one map, each once', (tester) async {
    await open(tester);
    await select(tester, 'Pets');
    await choose(tester, 'Birds', 'Show in map');
    expect(commands.calls, ['map 1 2 3 4']);
    expect(controller.selectedCount, 2, reason: 'SEL-8');
  });

  testWidgets('COL-12 the photos of the selected albums are shown in one slideshow, each once', (tester) async {
    await open(tester);
    await select(tester, 'Pets');
    await choose(tester, 'Birds', 'Slideshow');
    expect([for (final id in slideshows.single.$1) id.value], [1, 2, 3, 4]);
    expect(slideshows.single.$2, isNull);
    expect(controller.selectedCount, 2, reason: 'SEL-8');
  });

  testWidgets('COL-12, TAB-3 the slideshow of one saved album has the order of the album', (tester) async {
    const order = SortOrder(SortField.name, descending: false);
    const album = SavedAlbum(
      id: SavedAlbumId(volume: 'primary', path: 'Pictures/Cats.spalbum'),
      filter: PhotoFilter(words: 'cat'),
      order: order,
      created: 1,
    );
    photos
      ..filtered = [2, 4]
      ..saved = [(album, const PhotoGroup(images: 2, videos: 0, bytes: 1, cover: []))];
    await open(tester);
    await choose(tester, 'Cats', 'Slideshow');
    expect([for (final id in slideshows.single.$1) id.value], [2, 4]);
    expect(slideshows.single.$2, order);
  });

  testWidgets('COL-12 without an album, or with the recycle bin, there is no map and no slideshow', (tester) async {
    photos.bin[9] = 1;
    await open(tester);
    expect(await active(tester, 'More', ['Slideshow', 'Show in map']), isEmpty);
    await select(tester, 'Everything');
    expect(await active(tester, 'More', ['Slideshow', 'Show in map']), ['Slideshow', 'Show in map']);
    controller.selectAll();
    await tester.pumpAndSettle();
    expect(await active(tester, 'More', ['Slideshow', 'Show in map']), isEmpty);
  });

  testWidgets('ALB-10 a saved album asks whether its content is deleted too', (tester) async {
    const id = SavedAlbumId(volume: 'primary', path: 'Pictures/Cats.spalbum');
    const album = SavedAlbum(
      id: id,
      filter: PhotoFilter(words: 'cat'),
      order: SortOrder.initial,
      created: 1,
    );
    const group = PhotoGroup(images: 1, videos: 1, bytes: 1, cover: []);
    photos
      ..saved = [(album, group)]
      ..filtered = [1, 2];
    await settings.setAlbums(settings.albums.withFrequent(id, isFrequent: true));
    await open(tester);
    Future<void> answer(String text) async {
      await choose(tester, 'Cats', 'Delete');
      expect(find.text('Delete the content too?'), findsOneWidget);
      expect(find.textContaining('“Cats” shows 1 photo and 1 video now.'), findsOneWidget);
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await answer('Cancel');
    expect([...commands.calls, ...photos.commands], isEmpty);
    await answer('Yes');
    expect(commands.calls, ['delete 1 2']);
    await commands.removal?.remove();
    expect(photos.commands, ['delete Cats']);
    expect(settings.albums.frequent, isEmpty);
    await commands.removal?.undo();
    await tester.pumpAndSettle();
    expect(photos.saved.single.$1.filter.words, 'cat');
    expect(settings.albums.frequent, [id.key]);
    photos.saved = [(album, group)];
    await answer('No');
    expect(photos.commands.last, 'delete Cats');
    expect(commands.calls, hasLength(1));
  });

  group('COL-25 many albums', () {
    /// "Everything" and Album 20 to 01, by number.
    setUp(() {
      photos
        ..bin[9] = 1
        ..contents = [for (var i = 1; i <= 20; i++) folderContent('Pictures/Album ${'$i'.padLeft(2, '0')}', images: i)];
    });

    Finder title(String text) => find.text(text);

    bool isShown(String name) => controller.shown?.all.any((album) => album.name == name) ?? false;

    testWidgets('only the first 6 are shown, the title opens all, and Back returns to the old place', (tester) async {
      await open(tester, size: const Size(400, 700));
      expect(controller.shown?.other, hasLength(6));
      expect((isShown('Album 16'), isShown('Album 15')), (true, false));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -150));
      await tester.pumpAndSettle();
      final place = controller.scroll.offset;
      expect(place, greaterThan(0));
      await tap(tester, title('Other albums (22)'));
      expect((controller.section, controller.shownCount), (AlbumSection.other, 22));
      expect((controller.scroll.offset, controller.isScrolled.value), (0, false));
      expect(find.textContaining('Other albums'), findsNothing);
      expect(find.text('Frequently used'), findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(controller.isScrolled.value, isTrue);
      expect(controller.closeSection(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.scroll.offset, place);
      // It begins at the top each time.
      controller.openSection(AlbumSection.other);
      await tester.pumpAndSettle();
      expect(controller.scroll.offset, 0);
    });

    testWidgets('an opened album returns to the opened part', (tester) async {
      await open(tester);
      await tap(tester, title('Other albums (22)'));
      await tap(tester, tileOf('Album 12'));
      expect(find.text('photos of Album 12'), findsOneWidget);
      controller.close();
      await tester.pumpAndSettle();
      expect((controller.section, isShown('Album 12')), (AlbumSection.other, true));
    });

    testWidgets('whole rows are shown on a wider screen', (tester) async {
      await open(tester, size: const Size(800, 1600));
      expect(controller.shown?.other, hasLength(8));
      tester.view.physicalSize = const Size(600, 1600);
      await tester.pumpAndSettle();
      expect(controller.shown?.other, hasLength(6));
    });

    testWidgets('a part that fits has a plain title without an arrow', (tester) async {
      photos.people.persons = [for (var i = 1; i <= 6; i++) fakePerson(i)];
      await open(tester, size: const Size(400, 2400));
      expect(title('People'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      photos.people.persons = [for (var i = 1; i <= 7; i++) fakePerson(i)];
      photos.changed.add(null);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(title('People (7)')), isSemantics(isButton: true, isHeader: true));
      await tap(tester, title('People (7)'));
      expect(controller.shown?.people, hasLength(7));
      expect(controller.shown?.other, isEmpty);
      // Nobody is left.
      photos.people.persons = [];
      photos.changed.add(null);
      await tester.pumpAndSettle();
      expect(controller.section, isNull);
      expect(title('Other albums (22)'), findsOneWidget);
    });

    testWidgets('the recycle bin is only in the full list', (tester) async {
      await open(tester);
      expect(tileOf('Recycle bin'), findsNothing);
      controller.openSection(AlbumSection.other);
      expect(controller.shown?.all.last.id, const FixedAlbumId(FixedAlbum.recycleBin));
    });

    testWidgets('COL-24 only what can be seen is selected', (tester) async {
      await open(tester);
      await run(tester, 'Select all');
      expect(controller.selectedCount, controller.shown?.all.length);
      expect(controller.selectedAlbums.any((album) => album.name == 'Album 10'), isFalse);
      controller.clearSelection();
      await tester.pumpAndSettle();
      await select(tester, 'Album 20');
      await tap(tester, title('Other albums (22)'));
      expect([for (final album in controller.selectedAlbums) album.name], ['Album 20']);
      await run(tester, 'Select all');
      expect(controller.selectedCount, 22);
      controller.closeSection();
      expect(controller.selectedCount, 6);
      controller.clearSelection();
      await tester.pumpAndSettle();
      await select(tester, 'Album 20');
      await controller.chooseOrder(AlbumField.name);
      expect((isShown('Album 20'), controller.isSelecting), (false, false));
    });

    testWidgets('COL-24 with an album of another part selected, the title does nothing', (tester) async {
      photos.contents = [...photos.contents, folderContent('Viber/media/Viber Images', images: 1)];
      await open(tester);
      await select(tester, 'Viber');
      await tap(tester, title('Other albums (22)'));
      expect((controller.section, controller.selectedCount), (null, 1));
    });

    testWidgets('SEA-20 the search covers all parts and ends in the opened one', (tester) async {
      photos.people.persons = [fakePerson(1, name: 'Album lover')];
      await open(tester);
      await tap(tester, title('Other albums (22)'));
      controller.search('album', nameOf: (album) => album.name);
      await tester.pumpAndSettle();
      expect(controller.shownCount, 21);
      expect(title('Other albums'), findsOneWidget);
      controller.endSearch();
      await tester.pumpAndSettle();
      expect((controller.section, controller.shownCount), (AlbumSection.other, 22));
    });

    testWidgets('COL-22 a new album is shown although it is one of the last', (tester) async {
      await open(tester, size: const Size(400, 700));
      Future<void> create(String name) async {
        await tap(tester, button('New album'));
        await tester.enterText(find.byType(TextField), name);
        await tap(tester, find.text('Create'));
        expect(controller.section, AlbumSection.other);
        final tile = tester.getRect(tileOf(name));
        expect(tile.top, greaterThanOrEqualTo(0));
        expect(tile.bottom, lessThanOrEqualTo(700));
      }

      await create('Holiday');
      controller.showBeginning();
      await tester.pumpAndSettle();
      await create('Summer');
    });
  });

  testWidgets('ALB-7 the recycle bin is the last tile and has no commands', (tester) async {
    photos.bin[9] = 1;
    await open(tester);
    expect(tiles(tester).last, isEmpty);
    await select(tester, 'Recycle bin');
    expect((isActive(tester, 'Copy/Move'), isActive(tester, 'Hide')), (false, false));
    expect(await active(tester, 'More', ['Rename', 'Delete', 'Move to Frequently used']), isEmpty);
  });
}
