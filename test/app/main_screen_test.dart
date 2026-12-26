import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/tag_list.dart';
import 'package:simplyphoto/shared/task_queue.dart';

import '../fakes.dart';

void main() {
  Future<void> start(WidgetTester tester, {FakePhotos? photos, FakeAccess? access, FakeActions? actions}) async {
    final store = MemorySettings();
    final library = photos ?? FakePhotos(40);
    final stars = PhotoStars(library);
    unawaited(stars.load());
    final notice = FakeNotice();
    final services = AppServices(
      appSettings: await AppSettings.load(store),
      actions: actions ?? FakeActions(),
      openVideo: (_) async => FakeVideo(),
      photos: library,
      stars: stars,
      tasks: TaskQueue(notice),
      notice: notice,
      tagList: TagList(photos: library, store: store, file: MemoryFile()),
      settings: store,
      access: access ?? FakeAccess(fullAccess),
      updateLibrary: () async {},
    );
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

  testWidgets('TAB-2 swiping over the photos changes the tab, but not on the Map tab', (tester) async {
    await start(tester);
    await swipe(tester, -400);
    expect(currentTab(tester), MainTab.albums.index);
    await swipe(tester, -400);
    expect(currentTab(tester), MainTab.map.index);
    await swipe(tester, 400);
    expect(currentTab(tester), MainTab.map.index);
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.albums.index);
  });

  testWidgets('TAB-5 Back on another tab goes to Camera, on Camera it may leave the app', (tester) async {
    await start(tester);
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.camera.index);
    expect(tester.widget<PopScope<void>>(find.byType(PopScope<void>)).canPop, isTrue);
  });

  testWidgets('TAB-3 the Camera tab keeps its scroll position', (tester) async {
    await start(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    double offset() => tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller?.offset ?? -1;
    final before = offset();
    expect(before, greaterThan(100));
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera'));
    await tester.pumpAndSettle();
    expect(offset(), before);
  });

  testWidgets('COL-11 an album opens inside the tab; Back or a tap on the tab name returns to the tiles', (
    tester,
  ) async {
    final photos = FakePhotos(40)..contents = [folderContent('Pictures/Pets', images: 40)];
    await start(tester, photos: photos);
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    for (final leave in [tester.binding.handlePopRoute, () => tester.tap(find.text('Albums'))]) {
      await tester.tap(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      expect(find.text('Pets (40)'), findsOneWidget);
      expect(find.byType(TabBar), findsOneWidget);
      expect((photos.sources.last as AlbumPhotos).album.key, 'folder:primary:pictures/pets');
      await leave();
      await tester.pumpAndSettle();
      expect(currentTab(tester), MainTab.albums.index);
      expect(find.text('Pets (40)'), findsNothing);
      expect(find.text('Pets'), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(currentTab(tester), MainTab.camera.index);
  });

  testWidgets('VIE-29 the screen saver loses its photo when the album is hidden', (tester) async {
    final photos = FakePhotos(4)..contents = [folderContent('Pictures/Pets', images: 4)];
    final actions = FakeActions()..screenSaver = 'test://1';
    await start(tester, photos: photos, actions: actions);
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    photos.shownAddresses = {'test://1'};
    Future<void> hide() async {
      await tester.longPress(find.widgetWithText(AlbumTile, 'Pets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hide'));
      await tester.pumpAndSettle();
    }

    await hide();
    expect(actions.screenSaver, 'test://1');
    photos.shownAddresses = {};
    photos.contents = [folderContent('Pictures/Birds', images: 1), folderContent('Pictures/Pets/Birds', images: 1)];
    await tester.tap(find.text('OK'));
    photos.changed.add(null);
    await tester.pumpAndSettle();
    await tester.longPress(find.widgetWithText(AlbumTile, 'Pictures/Birds'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(actions.screenSaver, isNull);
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
      expect(find.text('Albums'), findsNothing);
      await swipe(tester, -400);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(currentTab(tester), MainTab.camera.index);
      await select(tester, [2]);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Albums'), findsOneWidget);
    });

    testWidgets('SEL-5 a selection in an album ends before the album closes', (tester) async {
      final photos = FakePhotos(40)..contents = [folderContent('Pictures/Pets', images: 40)];
      await start(tester, photos: photos);
      await tester.tap(find.text('Albums'));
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
        await tester.tap(find.text('Cancel'));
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
}
