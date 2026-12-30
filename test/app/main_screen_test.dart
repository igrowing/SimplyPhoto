import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/top_line.dart';

import '../fakes.dart';
import 'fake_services.dart';

/// Answers the question of a delete command.
Future<void> confirmDelete(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
}

void main() {
  Future<void> start(
    WidgetTester tester, {
    FakePhotos? photos,
    FakeAccess? access,
    FakeActions? actions,
    FakeMap? map,
    MemorySettings? memory,
    FakeProblemSource? problems,
  }) async {
    final services = await fakeServices(
      photos ?? FakePhotos(40),
      access: access,
      actions: actions,
      map: map,
      memory: memory,
      problems: problems,
    );
    unawaited(services.stars.load());
    await tester.pumpWidget(SimplyPhotoApp(services: Future.value(services)));
    await tester.pumpAndSettle();
  }

  int currentTab(WidgetTester tester) => tester.widget<TabBar>(find.byType(TabBar)).controller?.index ?? -1;

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.fling(find.byType(TabBarView), Offset(dx, 0), 1000);
    await tester.pumpAndSettle();
  }

  testWidgets('TAB-4 opens on the Camera tab, GAL-35 without an app bar', (tester) async {
    await start(tester);
    expect(currentTab(tester), MainTab.camera.index);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(CustomScrollView), findsOneWidget);
  });

  testWidgets('NFR-15 the app follows the languages of the phone, and the choice in the settings', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fi', 'FI'), Locale('de', 'AT')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await start(tester);
    expect(tabNamed('Alben'), findsOneWidget);
    await start(tester, memory: MemorySettings()..values['settings.language'] = 'zh-Hant');
    expect(tabNamed('相簿'), findsOneWidget);
  });

  testWidgets('TAB-2 swiping over the photos changes the tab, but not on the Map tab', (tester) async {
    await start(tester);
    await swipe(tester, -400);
    expect(currentTab(tester), MainTab.albums.index);
    await swipe(tester, -400);
    expect(currentTab(tester), MainTab.map.index);
    await swipe(tester, 400);
    expect(currentTab(tester), MainTab.map.index);
    await tester.tap(tabNamed('Albums'));
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.albums.index);
  });

  testWidgets('TAB-5 Back leads to the tab the user came from, one after the other', (tester) async {
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await start(tester);
    await swipe(tester, -400);
    await swipe(tester, -400);
    expect(currentTab(tester), MainTab.map.index);
    await back();
    expect(currentTab(tester), MainTab.albums.index);
    await back();
    expect(currentTab(tester), MainTab.camera.index);
    expect(tester.widget<PopScope<void>>(find.byType(PopScope<void>)).canPop, isTrue);
    // Also in the other direction, and nobody goes around in circles.
    for (final tab in ['Map', 'Albums', 'Map', 'Albums']) {
      await tester.tap(tabNamed(tab));
      await tester.pumpAndSettle();
    }
    await back();
    expect(currentTab(tester), MainTab.map.index);
    await back();
    expect(currentTab(tester), MainTab.camera.index);
  });

  testWidgets('TAB-5 Back on a tab opened from Camera goes to Camera, on Camera it may leave the app', (tester) async {
    await start(tester);
    await tester.tap(tabNamed('Map'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.camera.index);
    expect(tester.widget<PopScope<void>>(find.byType(PopScope<void>)).canPop, isTrue);
  });

  testWidgets('COL-25, NAV-2 Back leads from an album to the opened part, then to all albums', (tester) async {
    final photos = FakePhotos(40)
      ..contents = [for (var i = 1; i <= 9; i++) folderContent('Pictures/Album $i', images: i)];
    await start(tester, photos: photos);
    await tester.tap(tabNamed('Albums'));
    await tester.pumpAndSettle();
    final title = find.textContaining('Other albums (');
    await tester.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).hitTestable().last);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(HeadingLine), findsOneWidget);
    await tester.tap(find.widgetWithText(AlbumTile, 'Album 9'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Album 9 ('), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(HeadingLine), matching: title), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.albums.index);
    expect(find.byType(HeadingLine), findsNothing);
  });

  testWidgets('TAB-3 the Camera tab keeps its scroll position', (tester) async {
    await start(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    double offset() => tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller?.offset ?? -1;
    final before = offset();
    expect(before, greaterThan(100));
    await tester.tap(tabNamed('Map'));
    await tester.pumpAndSettle();
    await tester.tap(tabNamed('Camera'));
    await tester.pumpAndSettle();
    expect(offset(), before);
  });

  testWidgets('MAP-13 the keyboard of the map does not come back when a photo of another tab is closed', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(tabNamed('Map'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(tabNamed('Camera'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.byType(PhotoPreview).first);
    await tester.pumpAndSettle();
    expect(find.byType(ViewerScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ViewerScreen), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('TAB-9 the tabs tell how many photos and albums they have', (tester) async {
    final photos = FakePhotos(1234)
      ..contents = [folderContent('Pictures/Pets', images: 40), folderContent('Pictures/Trip', images: 2)];
    await start(tester, photos: photos);
    expect(find.text('Camera (1,234)'), findsOneWidget);
    await tester.tap(tabNamed('Albums'));
    await tester.pumpAndSettle();
    final tiles = tester.widgetList<AlbumTile>(find.byType(AlbumTile, skipOffstage: false)).length;
    expect(find.text('Albums ($tiles)'), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
  });

  testWidgets(
    'COL-11, GAL-37 an album opens inside the tab, its name takes the place of the tabs; Back or the arrow returns',
    (tester) async {
      final photos = FakePhotos(40)..contents = [folderContent('Pictures/Pets', images: 40)];
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      for (final leave in [tester.binding.handlePopRoute, () => tester.tap(find.byTooltip('Back'))]) {
        await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
        await tester.pumpAndSettle();
        expect(find.text('Pets (40)'), findsOneWidget);
        expect(find.byType(TabBar), findsNothing);
        // It is the last album, so the swipe leads nowhere (COL-26).
        await swipe(tester, -400);
        expect(find.text('Pets (40)'), findsOneWidget);
        expect((photos.sources.last as AlbumPhotos).album.key, 'folder:primary:pictures/pets');
        await leave();
        await tester.pumpAndSettle();
        expect(currentTab(tester), MainTab.albums.index);
        expect(find.byType(TabBar), findsOneWidget);
        expect(find.text('Pets (40)'), findsNothing);
        expect(find.text('Pets'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(currentTab(tester), MainTab.camera.index);
    },
  );

  testWidgets('COL-27 only the menu of an opened album can hide it', (tester) async {
    final photos = FakePhotos(40)..contents = [folderContent('Pictures/Pets', images: 40)];
    await start(tester, photos: photos);
    final item = find.widgetWithText(ListTile, 'Hide album');
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> closeMenu() async {
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }

    final more = find.widgetWithText(ToolbarButton, 'More').hitTestable();
    await tap(more);
    expect(find.text('Columns'), findsOneWidget);
    expect(item, findsNothing);
    await closeMenu();
    await tap(tabNamed('Albums'));
    // It is there, but inactive, for an album of the app (COL-14).
    await tap(find.widgetWithText(AlbumTile, 'All photos'));
    await tap(more);
    expect(tester.widget<ListTile>(item).enabled, isFalse);
    await closeMenu();
    await tap(find.byTooltip('Back'));
    await tap(find.widgetWithText(AlbumTile, 'Pets'));
    // While selecting, the commands are for the photos.
    await tester.longPress(find.bySemanticsLabel(RegExp('^Photo 2 of')).hitTestable());
    await tester.pumpAndSettle();
    await tap(more);
    expect(item, findsNothing);
    await closeMenu();
    await tap(find.byTooltip('End selection'));
    await tap(more);
    await tap(item);
    await tap(find.widgetWithText(ListTile, 'Hide'));
    expect(find.textContaining('“Pets” is hidden'), findsOneWidget);
    expect(tabNamed('Albums'), findsOneWidget);
    expect(find.widgetWithText(AlbumTile, 'Pets'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('VIE-29 the screen saver loses its photo when the album is hidden', (tester) async {
    final photos = FakePhotos(4)..contents = [folderContent('Pictures/Pets', images: 4)];
    final actions = FakeActions()..screenSaver = 'test://1';
    await start(tester, photos: photos, actions: actions);
    await tester.tap(tabNamed('Albums'));
    await tester.pumpAndSettle();
    photos.shownAddresses = {'test://1'};
    Future<void> confirmHide() async {
      await tester.tap(find.widgetWithText(ToolbarButton, 'Hide'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Hide'));
      await tester.pumpAndSettle();
    }

    Future<void> hide() async {
      await tester.longPress(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await confirmHide();
    }

    await hide();
    expect(actions.screenSaver, 'test://1');
    photos.shownAddresses = {};
    photos.contents = [folderContent('Pictures/Birds', images: 1), folderContent('Pictures/Pets/Birds', images: 1)];
    photos.changed.add(null);
    await tester.pumpAndSettle();
    await tester.longPress(find.byWidgetPredicate((tile) => tile is AlbumTile && tile.album.name == 'Pictures/Birds'));
    await tester.pumpAndSettle();
    await confirmHide();
    expect(actions.screenSaver, isNull);
  });

  testWidgets('STA-7 after a crash the next start offers the report once, and shows the text before sharing', (
    tester,
  ) async {
    final actions = FakeActions();
    final problems = FakeProblemSource()
      ..exits = [(time: DateTime(2026, 12, 27), isNative: true, description: null, trace: null)];
    await start(tester, actions: actions, problems: problems);
    expect(find.text('The app closed unexpectedly'), findsOneWidget);
    await tester.tap(find.text('Share report'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Native crash'), findsOneWidget);
    expect(actions.sharedText, isNull);
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(actions.sharedText, contains('Native crash'));
    await tester.pumpWidget(const SizedBox());
    await start(tester, problems: problems);
    expect(find.text('The app closed unexpectedly'), findsNothing);
  });

  testWidgets('STA-7 "Not now" only closes the question', (tester) async {
    final problems = FakeProblemSource()
      ..exits = [(time: DateTime(2026, 12, 27), isNative: true, description: null, trace: null)];
    await start(tester, problems: problems);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.camera.index);
    expect(problems.files, hasLength(2));
  });

  group('sharing', () {
    Future<void> shareTwo(WidgetTester tester) async {
      await tester.longPress(find.byType(PhotoPreview).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PhotoPreview).at(2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share').last);
      await tester.pumpAndSettle();
    }

    testWidgets('BAK-18 says that entered data is not included, and shares only if the user agrees', (tester) async {
      final actions = FakeActions();
      final photos = FakePhotos(40);
      photos.incomplete = {for (var id = 0; id < 50; id++) id};
      await start(tester, photos: photos, actions: actions);
      await shareTwo(tester);
      expect(find.textContaining('For 2 of the photos'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(actions.calls.where((call) => call.startsWith('share')), isEmpty);
      await tester.tap(find.text('Share').last);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Share')));
      await tester.pumpAndSettle();
      expect(actions.calls.where((call) => call.startsWith('share')), hasLength(1));
    });

    testWidgets('BAK-18 nothing is asked if all is in the files', (tester) async {
      final actions = FakeActions();
      await start(tester, actions: actions);
      await shareTwo(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(actions.calls.where((call) => call.startsWith('share')), hasLength(1));
    });

    testWidgets('BAK-19, SEL-7 says how many photos can be shared at once', (tester) async {
      await start(tester, photos: FakePhotos(150));
      await tester.longPress(find.byType(PhotoPreview).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share').last);
      await tester.pumpAndSettle();
      expect(find.text('At most 100 photos can be shared at once. Select fewer.'), findsOneWidget);
    });
  });

  testWidgets('PRM-1, PRM-4 explains all-files access, and says when access is missing', (tester) async {
    final access = FakeAccess(const AccessState(sdk: 36));
    await start(tester, photos: FakePhotos(0), access: access);
    expect(find.text('Access to your photo files'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(access.calls, ['media']);
    expect(find.text('SimplyPhoto has no access to your photos yet.'), findsOneWidget);
    await tester.tap(find.text('Allow access'));
    await tester.pumpAndSettle();
    expect(access.calls, ['media', 'media']);
  });

  testWidgets('CAM-5 says that no camera photos were found and offers the Albums tab', (tester) async {
    await start(tester, photos: FakePhotos(0));
    expect(find.text('No photos or videos of the camera were found.'), findsOneWidget);
    await tester.tap(find.text('Show albums'));
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.albums.index);
  });

  group('search and filter', () {
    Future<void> search(WidgetTester tester, String text) async {
      await tester.tap(find.text('Search').hitTestable());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, text.isEmpty ? 'Search all words' : 'Search all words (2)'));
      await tester.pumpAndSettle();
    }

    Future<void> filter(WidgetTester tester, String words) async {
      await tester.tap(find.text('More').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Filter'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Find'), words);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    bool canLeaveApp(WidgetTester tester) => tester.widget<PopScope<void>>(find.byType(PopScope<void>)).canPop;

    testWidgets('SEA-16, GAL-30, GAL-31 Back ends the search, then the filter, then nothing is left', (tester) async {
      await start(tester);
      await filter(tester, 'cat');
      expect(find.text('Filter: cat (2)'), findsOneWidget);
      await search(tester, 'dog');
      expect(find.text('Search: dog (2)'), findsOneWidget);
      expect(find.text('Filter: cat (2)'), findsNothing);
      expect(canLeaveApp(tester), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Filter: cat (2)'), findsOneWidget);
      // GAL-37: so does the arrow.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Filter: cat (2)'), findsNothing);
      expect(canLeaveApp(tester), isTrue);
    });

    testWidgets('SEA-17 an empty text ends the search, FIL-11 the filter shows its conditions again', (tester) async {
      await start(tester);
      await search(tester, 'dog');
      await search(tester, '');
      expect(find.textContaining('Search: '), findsNothing);
      await filter(tester, 'cat');
      await tester.tap(find.text('More').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Filter'));
      await tester.pumpAndSettle();
      expect(find.text('cat'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Filter: '), findsNothing);
    });

    testWidgets('SEA-1, NAV-2 the search from the Albums tab leaves the open album as it was', (tester) async {
      await start(tester, photos: FakePhotos(40)..contents = [folderContent('Pictures/Pets', images: 40)]);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await search(tester, 'dog');
      expect(find.text('Search: dog (2)'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await search(tester, 'dog');
      await tester.longPress(find.byKey(const ValueKey(2)).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Search: dog (2)'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Pets (40)'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(tabNamed('Camera'));
      await tester.pumpAndSettle();
      expect(canLeaveApp(tester), isTrue);
    });

    testWidgets('GAL-29 an order chosen in a result is that of the tab below', (tester) async {
      final photos = FakePhotos(40);
      await start(tester, photos: photos);
      await search(tester, 'dog');
      await tester.tap(find.text('Date').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Size'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Size').hitTestable(), findsOneWidget);
      expect(photos.sources.last, isA<CameraPhotos>());
    });

    testWidgets('SEA-18 a result that became empty offers to change it', (tester) async {
      final photos = FakePhotos(40);
      await start(tester, photos: photos);
      await filter(tester, 'cat');
      photos
        ..filtered = []
        ..changed.add(null);
      await tester.pumpAndSettle();
      expect(find.text('Nothing was found for “cat”.'), findsOneWidget);
      await tester.tap(find.text('Change filter'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'cat'), findsOneWidget);
    });

    testWidgets('ALB-1 to ALB-3 conditions are saved as an album and open with their order', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(500, 1600);
      addTearDown(tester.view.reset);
      final photos = FakePhotos(40)
        ..contents = [folderContent('DCIM/Camera', images: 40), folderContent('Pictures/Pets', images: 4)];
      await start(tester, photos: photos);
      Future<void> saveAs(String offered) async {
        await tester.tap(find.byTooltip('More').hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save as album'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextField, offered), findsOneWidget);
      }

      await tester.tap(find.text('More').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Filter'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Find'), 'cat');
      await tester.pump(const Duration(milliseconds: 400));
      await saveAs('cat');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(photos.commands, ['save cat in DCIM/Camera']);
      // The suggested name is not in use, and one in use is not simply overwritten.
      await saveAs('cat 2');
      await tester.enterText(find.widgetWithText(TextField, 'cat 2'), 'cat');
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(photos.commands, hasLength(1));
      expect(find.text('Save as album'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(photos.commands, hasLength(2));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'cat'));
      await tester.pumpAndSettle();
      expect(find.text('cat (2)'), findsOneWidget);
      expect((photos.sources.last as FilteredPhotos).filter.words, 'cat');
    });
  });

  group('commands', () {
    Finder photo(int id) => find.byKey(ValueKey(id));

    Future<void> select(WidgetTester tester, List<int> ids) async {
      await tester.longPress(photo(ids.first));
      await tester.pumpAndSettle();
      for (final id in ids.skip(1)) {
        await tester.tap(photo(id));
        await tester.pumpAndSettle();
      }
    }

    Future<void> transfer(WidgetTester tester, String kind) async {
      await tester.tap(find.text('Copy/Move'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, kind));
      await tester.pumpAndSettle();
    }

    Future<void> tag(WidgetTester tester) async {
      await tester.longPress(find.text('Fav./Tags'));
      await tester.pumpAndSettle();
      final people = find.byKey(const ValueKey('People'));
      await tester.tap(find.descendant(of: people, matching: find.byIcon(Icons.add_circle_outline)));
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    testWidgets('TAB-6 the number of selected photos takes the place of the tabs, Back ends it', (tester) async {
      await start(tester);
      await select(tester, [2, 3]);
      expect(find.text('2 selected'), findsOneWidget);
      expect(tabNamed('Albums'), findsNothing);
      await swipe(tester, -400);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(currentTab(tester), MainTab.camera.index);
      await select(tester, [2]);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('End selection'));
      await tester.pumpAndSettle();
      expect(tabNamed('Albums'), findsOneWidget);
    });

    testWidgets('SEL-5 a selection in an album ends before the album closes', (tester) async {
      final photos = FakePhotos(40)..contents = [folderContent('Pictures/Pets', images: 40)];
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await select(tester, [2]);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Pets (40)'), findsOneWidget);
      await select(tester, [2]);
      await tester.binding.handlePopRoute();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlbumTile), findsWidgets);
      expect(find.text('1 selected'), findsNothing);
    });

    testWidgets('COL-26, TAB-6 a swipe leads to the next album with its heading, but not while selecting', (
      tester,
    ) async {
      final photos = FakePhotos(40)
        ..contents = [folderContent('Pictures/Pets', images: 9), folderContent('Pictures/Birds', images: 4)];
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await select(tester, [2]);
      await swipe(tester, -400);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await swipe(tester, -400);
      expect(find.text('Birds (40)'), findsOneWidget);
      expect((photos.sources.last as AlbumPhotos).album.key, 'folder:primary:pictures/birds');
      // The commands belong to the new album now.
      await select(tester, [3]);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // A look at the other album changes nothing.
      final gesture = await tester.startGesture(const Offset(200, 300));
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(40, 0), timeStamp: const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump();
      expect(find.text('Birds (40)'), findsOneWidget);
      await gesture.up(timeStamp: const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Birds (40)'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tabNamed('Albums'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('OPS-8 delete asks first, and Cancel keeps photos and selection', (tester) async {
      final photos = FakePhotos(9);
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 photos?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(photos.commands, isEmpty);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('End selection'));
      await tester.pumpAndSettle();
      await tester.tap(photo(1));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(ViewerScreen), matching: find.text('Delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete 1 video?'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(photos.commands, isEmpty);
      expect(find.byType(ViewerScreen), findsOneWidget);
    });

    testWidgets('OPS-8 the question and the message do not call videos photos', (tester) async {
      final photos = FakePhotos(9)..videos = {2, 3};
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 videos?'), findsOneWidget);
      expect(find.text('You can restore everything from the recycle bin for 30 days.'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(photo(4));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 1 photo and 2 videos?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Moved to the recycle bin: 1 photo and 2 videos'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Restored: 1 photo and 2 videos'), findsOneWidget);
    });

    testWidgets('OPS-20 videos in the bin are called videos', (tester) async {
      final photos = FakePhotos(40)
        ..bin.addAll({50: 1900000000})
        ..videos = {50};
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'Recycle bin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Empty recycle bin'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 1 video for good?'), findsOneWidget);
      await tester.tap(find.text('Delete for good'));
      await tester.pumpAndSettle();
      expect(find.text('Deleted for good: 1 video'), findsOneWidget);
    });

    testWidgets('OPS-8 Undo brings deleted photos back within 6 seconds', (tester) async {
      final photos = FakePhotos(40);
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(find.text('2 photos moved to the recycle bin'), findsOneWidget);
      expect(tabNamed('Albums'), findsOneWidget, reason: 'the selection is over');
      expect(photo(2), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(photos.commands, ['bin 2 3', 'restore 2 3']);
      expect(photo(2), findsOneWidget);
      expect(find.text('2 photos restored'), findsOneWidget);
      await select(tester, [4]);
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      expect(photos.bin.keys, [4]);
    });

    testWidgets('VIE-29 the screen saver keeps its photo as long as that is in sight', (tester) async {
      final photos = FakePhotos(9)
        ..shownAddresses = {'test://2'}
        ..contents = [folderContent('Pictures/Pets', images: 1)];
      final actions = FakeActions()..screenSaver = 'test://2';
      await start(tester, photos: photos, actions: actions);

      await select(tester, [1]);
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(actions.screenSaver, 'test://2', reason: 'another photo');
      photos.shownAddresses = {};
      await select(tester, [3]);
      await transfer(tester, 'Move');
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(actions.screenSaver, 'test://2', reason: 'a moved photo has no address until the system has read it');
      actions.screenSaver = 'test://4';
      await select(tester, [4]);
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(actions.screenSaver, isNull);
    });

    testWidgets('OPS-8 Undo stays when all photos of the open album were deleted', (tester) async {
      final photos = FakePhotos(3)..contents = [folderContent('Pictures/Pets', images: 3)];
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await select(tester, [1, 2, 3]);
      photos.contents = [];
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(find.text('Moved to the recycle bin: 2 photos and 1 video'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(photos.commands, ['bin 1 2 3', 'restore 1 2 3']);
    });

    testWidgets('OPS-8 Undo stays when the viewer closes after its last photo was deleted', (tester) async {
      final photos = FakePhotos(1);
      await start(tester, photos: photos);
      await tester.tap(photo(1));
      await tester.pumpAndSettle();
      expect(find.byType(ViewerScreen), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(ViewerScreen), matching: find.text('Delete')));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(find.byType(ViewerScreen), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(photos.commands, ['bin 1', 'restore 1']);
    });

    for (final size in const [Size(400, 800), Size(800, 360)]) {
      testWidgets('OPS-8 the message about a deleted photo is not in the way of the next command, $size', (
        tester,
      ) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        final photos = FakePhotos(9);
        await start(tester, photos: photos);
        await tester.tap(photo(2));
        await tester.pumpAndSettle();
        for (final number in [2, 3, 4]) {
          await tester.tap(find.descendant(of: find.byType(ViewerScreen), matching: find.text('Delete')));
          await confirmDelete(tester);
          await tester.pumpAndSettle();
          expect(photos.commands.last, 'bin $number');
          expect(find.byType(SnackBar), findsWidgets);
        }
      });
    }

    testWidgets('OPS-15, OPS-22 a protected photo is named and nothing is deleted', (tester) async {
      final photos = FakePhotos(40)..protected.add(3);
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(find.text('DCIM/Camera/3.jpg'), findsOneWidget);
      expect(photos.commands, isEmpty);
    });

    testWidgets('OPS-1, FOL-8 to FOL-11 photos are moved and copied into a chosen album', (tester) async {
      final photos = FakePhotos(40)
        ..contents = [
          folderContent('Pictures/Pets', images: 3),
          folderContent('Pictures/Trips', images: 2),
          folderContent('DCIM/Camera', images: 1),
        ]
        ..refused.add('Pictures/Trips');
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await transfer(tester, 'Move');
      expect(find.text('Move to'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      // Only albums that are one folder can receive photos.
      expect(find.widgetWithText(AlbumTile, 'All photos'), findsNothing);
      expect(find.text('Used last'), findsNothing);
      FilledButton confirm() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'OK'));
      expect(confirm().onPressed, isNull);
      await tester.tap(find.widgetWithText(AlbumTile, 'Trips'));
      await tester.pumpAndSettle();
      expect(tester.widget<AlbumTile>(find.widgetWithText(AlbumTile, 'Trips')).isSelected, isTrue);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.textContaining('does not allow the app to save in this folder'), findsOneWidget);
      expect(photos.commands, isEmpty);
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(photos.commands, ['move to Pictures/Pets 2 3']);
      expect(find.text('2 photos moved to “Pets”'), findsOneWidget);
      // The last destination is offered first, and only once.
      await select(tester, [4]);
      await transfer(tester, 'Copy');
      expect(find.text('Copy to'), findsOneWidget);
      expect(find.text('Used last'), findsOneWidget);
      expect(find.widgetWithText(AlbumTile, 'Pets'), findsOneWidget);
      expect(confirm().onPressed, isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(photos.commands, ['move to Pictures/Pets 2 3']);
    });

    testWidgets('FOL-16, COL-22 photos can go into folders without photos and into new albums, not into the root', (
      tester,
    ) async {
      final photos = FakePhotos(9)
        ..contents = [folderContent('', images: 1), folderContent('Pictures/Pets', images: 3)]
        ..allFolders = const [
          PhotoFolder(volume: 'primary', path: '', count: 1),
          PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 3),
        ];
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 1600);
      addTearDown(tester.view.reset);
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New album'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Rome');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      // The Albums tab has the new album, but no folders.
      expect(find.widgetWithText(AlbumTile, 'Rome'), findsOneWidget);
      expect(find.widgetWithText(AlbumTile, 'Movies'), findsNothing);
      await tester.tap(tabNamed('Camera'));
      await tester.pumpAndSettle();
      await select(tester, [2]);
      await transfer(tester, 'Move');
      expect(
        [for (final tile in tester.widgetList<AlbumTile>(find.byType(AlbumTile))) tile.album.id.key],
        [
          'folder:primary:pictures/pets',
          'folder:primary:pictures/rome',
          'folder:primary:dcim',
          'folder:primary:movies',
          'folder:primary:pictures',
        ],
      );
      Finder iconOf(String album, IconData icon) =>
          find.descendant(of: find.widgetWithText(AlbumTile, album), matching: find.byIcon(icon));
      expect(iconOf('Rome', Icons.photo_album_outlined), findsOneWidget);
      expect(iconOf('Movies', Icons.folder_outlined), findsOneWidget);
      await tester.tap(find.widgetWithText(AlbumTile, 'Movies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(photos.commands.last, 'move to Movies 2');
    });

    group('OPS-25', () {
      late FakePhotos photos;

      Future<void> openDestinations(WidgetTester tester, String album, String kind) async {
        photos = FakePhotos(3)
          ..contents = [
            folderContent('Pictures/Pets', images: 3),
            folderContent('Pictures/Pets/Birds', images: 2),
            folderContent('Pictures/Flowers', images: 2),
          ]
          ..allFolders = const [
            PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 3),
            PhotoFolder(volume: 'primary', path: 'Pictures/Pets/Birds', count: 2),
            PhotoFolder(volume: 'primary', path: 'Pictures/Flowers', count: 2),
            PhotoFolder(volume: 'primary', path: 'WhatsApp/Media/WhatsApp Images', count: 2),
          ];
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(400, 1600);
        addTearDown(tester.view.reset);
        await start(tester, photos: photos);
        await tester.tap(tabNamed('Albums'));
        await tester.pumpAndSettle();
        await tester.longPress(find.widgetWithText(AlbumTile, album));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        await transfer(tester, kind);
      }

      List<String> offered(WidgetTester tester) => [
        for (final tile in tester.widgetList<AlbumTile>(find.byType(AlbumTile))) tile.album.name,
      ];

      Future<void> choose(WidgetTester tester, String album) async {
        await tester.tap(find.widgetWithText(AlbumTile, album));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      testWidgets('an album moves into another one as a whole', (tester) async {
        await openDestinations(tester, 'Flowers', 'Move');
        expect(find.text('Move to'), findsOneWidget);
        // FOL-16: also folders without photos of their own, but not the album itself.
        expect(offered(tester), ['Pets', 'Birds', 'DCIM', 'Movies', 'Pictures']);
        await choose(tester, 'Pets');
        expect(photos.commands, ['move folder Pictures/Flowers into Pictures/Pets']);
        expect(find.text('1 album moved to “Pets”'), findsOneWidget);
        expect(find.text('1 selected'), findsNothing);
      });

      testWidgets('an album cannot go into itself or below', (tester) async {
        await openDestinations(tester, 'Pets', 'Copy');
        expect(offered(tester), ['Flowers', 'DCIM', 'Movies', 'Pictures']);
        await choose(tester, 'Flowers');
        // Photo by photo, with the subfolders.
        expect(photos.commands, ['copy to Pictures/Flowers/Pets 1 2 3', 'copy to Pictures/Flowers/Pets/Birds 1 2 3']);
        expect(find.text('6 photos copied to “Flowers”'), findsOneWidget);
      });

      Future<void> openTwo(WidgetTester tester, List<PhotoFolder> folders, String kind) async {
        photos = FakePhotos(3)
          ..contents = [for (final folder in folders) folderContent(folder.path, volume: folder.volume, images: 1)]
          ..allFolders = folders;
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(400, 1600);
        addTearDown(tester.view.reset);
        await start(tester, photos: photos);
        await tester.tap(tabNamed('Albums'));
        await tester.pumpAndSettle();
        final albums = find.byWidgetPredicate((widget) => widget is AlbumTile && widget.album.name.contains('Snow'));
        await tester.longPress(albums.first);
        await tester.pumpAndSettle();
        if (albums.evaluate().length > 1) await tester.tap(albums.last);
        await tester.pumpAndSettle();
        await transfer(tester, kind);
        await choose(tester, 'Pets');
      }

      testWidgets('two albums of the same name are copied into two folders', (tester) async {
        await openTwo(tester, const [
          PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 1),
          PhotoFolder(volume: 'primary', path: 'Pictures/Alps/Snow', count: 1),
          PhotoFolder(volume: 'primary', path: 'Pictures/Oslo/Snow', count: 1),
        ], 'Copy');
        expect(photos.commands, ['copy to Pictures/Pets/Snow 1 2 3', 'copy to Pictures/Pets/Snow(1) 1 2 3']);
      });

      testWidgets('OPS-5 on another storage the photos are moved, then the emptied folders go, the lowest first', (
        tester,
      ) async {
        await openTwo(tester, const [
          PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 1),
          PhotoFolder(volume: '1234-5678', path: 'Pictures/Snow', count: 1),
          PhotoFolder(volume: '1234-5678', path: 'Pictures/Snow/Ski', count: 1),
        ], 'Move');
        expect(photos.commands, [
          'move to Pictures/Pets/Snow 1 2 3',
          'move to Pictures/Pets/Snow/Ski 1 2 3',
          'remove Pictures/Snow/Ski',
          'remove Pictures/Snow',
        ]);
      });

      testWidgets('FOL-8 the screen has a toolbar with "+", search and order', (tester) async {
        await openDestinations(tester, 'Flowers', 'Move');
        await tester.tap(find.widgetWithText(ToolbarButton, 'Search').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'bir');
        await tester.pumpAndSettle();
        expect(offered(tester), ['Birds']);
        await tester.tap(find.byTooltip('Clear'));
        await tester.pumpAndSettle();
        expect(offered(tester), hasLength(5));
        await tester.tap(find.widgetWithText(ToolbarButton, 'New album').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Garden');
        await tester.tap(find.text('Create'));
        await tester.pumpAndSettle();
        expect(tester.widget<AlbumTile>(find.widgetWithText(AlbumTile, 'Garden')).isSelected, isTrue);
        // An album created with "+" that holds only another album is offered once, not as "Other folder" too.
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        photos.allFolders = [
          ...photos.allFolders,
          const PhotoFolder(volume: 'primary', path: 'Pictures/Garden/Roses', count: 1),
        ];
        await transfer(tester, 'Move');
        expect(offered(tester).where((name) => name.contains('Garden')), hasLength(1));
        await tester.tap(find.widgetWithText(AlbumTile, 'Garden'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(photos.commands, ['create Garden', 'move folder Pictures/Flowers into Pictures/Garden']);
      });
    });

    testWidgets('SEA-20 the search of the Albums tab finds albums, if the user asks for that', (tester) async {
      final photos = FakePhotos(3)
        ..contents = [folderContent('Pictures/Pets', images: 3), folderContent('Pictures/Trips', images: 2)];
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 900);
      addTearDown(tester.view.reset);
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(ToolbarButton, 'Search').hitTestable();
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
      await tester.tap(find.text('Only in album names'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus, isTrue, reason: 'typing goes on');
      await tester.enterText(find.byType(TextField), 'pet');
      await tester.pumpAndSettle();
      expect(find.byType(AlbumTile), findsOneWidget);
      await tester.tap(find.text('Show albums (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Search: pet (1)'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(find.widgetWithText(AlbumTile, 'Trips'), findsNothing);
      // The search goes on where it was, and a tap opens an album at once.
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
      await tester.enterText(find.byType(TextField), 'trip');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AlbumTile));
      await tester.pumpAndSettle();
      expect(find.text('Trips (3)'), findsOneWidget);
      // Inside an album photos are searched for.
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(tabNamed('Albums'), findsOneWidget);
      expect(find.widgetWithText(AlbumTile, 'Pets'), findsOneWidget);
    });

    testWidgets('COL-24, NAV-2 the number of selected albums takes the place of the tabs, Back ends it', (
      tester,
    ) async {
      final photos = FakePhotos(3)..contents = [folderContent('Pictures/Pets', images: 3)];
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      for (final leave in [tester.binding.handlePopRoute, () => tester.tap(find.byTooltip('End selection'))]) {
        await tester.longPress(find.byType(AlbumTile).first);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(find.byType(TabBar), findsNothing);
        await leave();
        await tester.pumpAndSettle();
        expect(currentTab(tester), MainTab.albums.index);
        expect(find.text('1 selected'), findsNothing);
      }
    });

    testWidgets('OPS-20 deleting for good asks first and cannot be undone', (tester) async {
      final photos = FakePhotos(40)..bin.addAll({50: 1900000000, 51: 1900000001});
      await start(tester, photos: photos);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AlbumTile, 'Recycle bin'));
      await tester.pumpAndSettle();
      expect(find.text('Recycle bin (2)'), findsOneWidget);
      for (final (answer, commands) in [
        ('Cancel', <String>[]),
        ('Delete for good', ['erase 50 51']),
      ]) {
        await tester.tap(find.text('Empty recycle bin'));
        await tester.pumpAndSettle();
        expect(find.text('Delete 2 photos for good?'), findsOneWidget);
        expect(find.text('This cannot be undone.'), findsOneWidget);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
        expect(photos.commands, commands);
      }
      expect(find.text('2 photos deleted for good'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('OPS-14 failed photos are named with the reason', (tester) async {
      final photos = FakePhotos(40);
      await start(tester, photos: photos);
      await select(tester, [2, 3, 4]);
      // It becomes unwritable after the check.
      photos.beforeChange = () async => photos.protected.add(3);
      await tag(tester);
      expect(find.text('2 of 3 photos changed'), findsOneWidget);
      expect(photos.metadata[2]?.tags, ['People']);
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.text('DCIM/Camera/3.jpg'), findsOneWidget);
      expect(find.text('The file is write-protected.'), findsOneWidget);
    });

    testWidgets('EDT-11, OPS-15 nothing is changed if a file is write-protected', (tester) async {
      final photos = FakePhotos(40)..protected.add(3);
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await tag(tester);
      expect(find.text('Nothing was changed'), findsOneWidget);
      expect(find.text('DCIM/Camera/3.jpg'), findsOneWidget);
      expect(photos.metadataChanges, isEmpty);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
    });

    testWidgets('LOK-1 messages follow the theme, OPS-11 and leave the toolbar free', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);
      await start(tester);
      await select(tester, [2, 3]);
      await tag(tester);
      final message = find.text('2 photos changed');
      final bar = tester.widget<Material>(find.ancestor(of: message, matching: find.byType(Material)).first);
      final colors = Theme.of(tester.element(find.text('Slideshow'))).colorScheme;
      expect(bar.color, colors.surfaceContainerHigh);
      expect(tester.getRect(message).bottom, lessThan(tester.getRect(find.text('Slideshow')).top - 24));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Columns'), findsOneWidget);
    });

    testWidgets('EDT-14 says for how many of the photos other apps see nothing', (tester) async {
      await start(tester, photos: FakePhotos(40)..videos = {2});
      Future<void> expectNote(List<int> ids, String note) async {
        await select(tester, ids);
        await tester.longPress(find.text('Fav./Tags'));
        await tester.pumpAndSettle();
        expect(find.textContaining(note), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('End selection'));
        await tester.pumpAndSettle();
      }

      await expectNote([2], 'Other apps do not see what you change here');
      await expectNote([2, 3], '1 of these photos has a format that cannot hold this');
    });

    testWidgets('EDT-6 the number of changed photos is reported', (tester) async {
      final photos = FakePhotos(40);
      await start(tester, photos: photos);
      await select(tester, [2, 3]);
      await tag(tester);
      expect(find.text('2 photos changed'), findsOneWidget);
    });

    testWidgets('GAL-12 a star that cannot be saved goes back and says why', (tester) async {
      final handle = tester.ensureSemantics();
      final photos = FakePhotos(40)..protected.add(3);
      await start(tester, photos: photos);
      final star = find.descendant(of: photo(3), matching: find.bySemanticsLabel('favourite, off'));
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(find.text('The star could not be saved. The file is write-protected.'), findsOneWidget);
      expect(star, findsOneWidget);
      handle.dispose();
    });

    testWidgets('OPS-11, OPS-13 a long task can be followed and cancelled in the app', (tester) async {
      final photos = FakePhotos(40)..beforeChange = () => Future<void>.delayed(const Duration(milliseconds: 400));
      await start(tester, photos: photos);
      await select(tester, [2]);
      await tester.longPress(photo(8));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Fav./Tags'));
      await tester.pumpAndSettle();
      final people = find.byKey(const ValueKey('People'));
      await tester.tap(find.descendant(of: people, matching: find.byIcon(Icons.add_circle_outline)));
      await tester.pump();
      await tester.tap(find.text('OK'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining(RegExp(r'^Changing photos: \d of 7$')), findsOneWidget);
      await tester.tap(find.widgetWithText(SnackBarAction, 'Cancel'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining(RegExp(r'^\d of 7 photos changed$')), findsOneWidget);
      expect(photos.metadata.length, lessThan(7));
    });

    testWidgets('OPS-11 the progress takes the place of an earlier message and goes when the task is done', (
      tester,
    ) async {
      final photos = FakePhotos(9);
      await start(tester, photos: photos);
      await select(tester, [2]);
      await tester.tap(find.text('Delete'));
      await confirmDelete(tester);
      await tester.pumpAndSettle();
      expect(find.text('1 photo moved to the recycle bin'), findsOneWidget);
      photos.beforeChange = () => Future<void>.delayed(const Duration(milliseconds: 1800));
      await select(tester, [3]);
      await tester.tap(find.text('Fav./Tags'));
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Changing photos: 0 of 1'), findsOneWidget);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('PRM-1 without access to files nothing is changed', (tester) async {
      final access = FakeAccess(const AccessState(sdk: 36, images: true, videos: true));
      final photos = FakePhotos(40);
      await start(tester, photos: photos, access: access);
      if (find.text('Not now').evaluate().isNotEmpty) await tester.tap(find.text('Not now').last);
      await tester.pumpAndSettle();
      await select(tester, [2, 3]);
      await tester.tap(find.text('Fav./Tags'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now').last);
      await tester.pumpAndSettle();
      expect(photos.metadataChanges, isEmpty);
      expect(find.text('To change photos and folders, SimplyPhoto needs access to your files.'), findsOneWidget);
    });
  });

  group('map', () {
    FakePhotos withPositions() {
      final photos = FakePhotos(6);
      for (var id = 1; id <= 3; id++) {
        photos.metadata[id] = const PhotoMetadata(latitude: 43.32, longitude: 11.33);
      }
      return photos;
    }

    testWidgets('COL-16, COL-17, MAP-10 the tab loads the map when it is chosen, and a pin opens a gallery', (
      tester,
    ) async {
      final (photos, map) = (withPositions(), FakeMap());
      await start(tester, photos: photos, map: map);
      expect(map.starts, 0);
      await tester.tap(tabNamed('Map'));
      await tester.pumpAndSettle();
      expect(map.starts, 1);
      expect(map.view?.isPaused, isFalse);
      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();
      expect(find.text('Photos on the map (3)'), findsOneWidget);
      // The gallery lies on top of the map (NAV-3).
      expect(map.view?.isPaused, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(currentTab(tester), 2);
      await tester.tap(tabNamed('Camera'));
      await tester.pumpAndSettle();
      expect(map.view?.isPaused, isTrue);
      expect(map.starts, 1);
    });

    testWidgets('MAP-31 the arrow on the Map tab leads to the tab before, as Back does', (tester) async {
      await start(tester, photos: withPositions(), map: FakeMap());
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(tabNamed('Map'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(currentTab(tester), MainTab.albums.index);
    });

    testWidgets('GAL-37 an arrow before "Photos on the map" returns to the map', (tester) async {
      final map = FakeMap();
      await start(tester, photos: withPositions(), map: map);
      await tester.tap(tabNamed('Map'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Photos on the map (3)'), findsNothing);
      expect(currentTab(tester), 2);
      expect(map.view?.isPaused, isFalse);
    });

    testWidgets('TAB-11 selected photos are shown on a map', (tester) async {
      final (photos, map) = (withPositions(), FakeMap());
      await start(tester, photos: photos, map: map);
      await tester.longPress(find.byType(PhotoPreview).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show in map'));
      await tester.pumpAndSettle();
      expect(map.starts, 1);
      expect(photos.sources.whereType<ChosenPhotos>().last.ids, [1]);
      expect(find.text('Search a place'), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
    });

    testWidgets('COL-12 a slideshow of an album has the order of the galleries there', (tester) async {
      final photos = withPositions()..contents = [folderContent('Pictures/Pets', images: 3)];
      const order = SortOrder(SortField.size, descending: true);
      final memory = MemorySettings();
      await memory.write('gallery.albums.order', order.encode());
      await start(tester, photos: photos, memory: memory);
      await tester.tap(tabNamed('Albums'));
      await tester.pumpAndSettle();
      await tester.longPress(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Slideshow'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final viewer = tester.widget<ViewerScreen>(find.byType(ViewerScreen));
      expect((viewer.isSlideshow, viewer.index, viewer.order), (true, 0, order));
      expect(photos.sources.whereType<ChosenPhotos>().last.ids, [1, 2, 3, 4, 5, 6]);
      // A touch ends the slideshow, and Back leads to the album, which is still selected.
      await tester.tapAt(const Offset(200, 300));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ViewerScreen), findsNothing);
      expect(find.text('1 selected'), findsOneWidget);
    });

    testWidgets('NAV-2 Back ends the selection and the search of a gallery on top first', (tester) async {
      await start(tester, photos: withPositions());
      await tester.tap(tabNamed('Map'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(PhotoPreview).last);
      await tester.pumpAndSettle();
      expect(find.byTooltip('End selection'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('End selection'), findsNothing);
      expect(find.text('Photos on the map (3)'), findsOneWidget);
    });
  });
}
