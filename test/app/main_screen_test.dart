import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/shared/app_settings.dart';

import '../fakes.dart';

void main() {
  Future<void> start(WidgetTester tester, {FakePhotos? photos, FakeAccess? access, FakeActions? actions}) async {
    final store = MemorySettings();
    final services = AppServices(
      appSettings: await AppSettings.load(store),
      actions: actions ?? FakeActions(),
      openVideo: (_) async => FakeVideo(),
      photos: photos ?? FakePhotos(40),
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
}
