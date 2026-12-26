import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/app/services.dart';

import 'package:simplyphoto/shared/app_settings.dart';

import '../fakes.dart';

void main() {
  Future<void> start(WidgetTester tester, {FakePhotos? photos, FakeAccess? access}) async {
    final store = MemorySettings();
    final services = AppServices(
      appSettings: await AppSettings.load(store),
      actions: FakeActions(),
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
    expect(find.byType(GridView), findsOneWidget);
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
    await tester.drag(find.byType(GridView), const Offset(0, -500));
    await tester.pumpAndSettle();
    double offset() => tester.widget<GridView>(find.byType(GridView)).controller?.offset ?? -1;
    final before = offset();
    expect(before, greaterThan(100));
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera'));
    await tester.pumpAndSettle();
    expect(offset(), before);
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
