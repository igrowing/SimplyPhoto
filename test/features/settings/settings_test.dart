import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/settings/settings_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';

import '../../fakes.dart';

void main() {
  late MemorySettings store;
  late AppSettings settings;
  late FakePhotos photos;

  setUp(() async {
    store = MemorySettings();
    settings = await AppSettings.load(store);
    photos = FakePhotos(3);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 1000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScreen(settings: settings, photos: photos),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('22 the defaults are those of the requirements', () {
    expect((settings.theme, settings.language), (AppTheme.system, null));
    expect(settings.slideshowInterval, const Duration(milliseconds: 1500));
    expect(settings.toolbarDelay, const Duration(seconds: 3));
    expect((settings.photoGap, settings.library.showVideos), (5, true));
  });

  test('22 all values are remembered', () async {
    await settings.setTheme(AppTheme.dark);
    await settings.setLanguage('en');
    await settings.setSlideshowInterval(const Duration(seconds: 4));
    await settings.setToolbarDelay(null);
    await settings.setPhotoGap(0);
    await settings.setLibrary(const LibraryOptions(showVideos: false));
    final again = await AppSettings.load(store);
    expect((again.theme, again.language, again.photoGap), (AppTheme.dark, 'en', 0));
    expect((again.slideshowInterval, again.toolbarDelay), (const Duration(seconds: 4), null));
    expect(again.library.showVideos, isFalse);
  });

  test('SET-4 invalid numbers are refused, and damaged values are not used', () async {
    expect(() => settings.setPhotoGap(-1), throwsFormatException);
    expect(() => settings.setSlideshowInterval(Duration.zero), throwsFormatException);
    expect(() => settings.setToolbarDelay(const Duration(hours: 1)), throwsFormatException);
    expect(settings.photoGap, 5);
    expect(store.values, isEmpty);
    store.values.addAll({'settings.photoGap': 'wide', 'settings.theme': 'pink', 'settings.library': '{'});
    final again = await AppSettings.load(store);
    expect((again.photoGap, again.theme, again.library), (5, AppTheme.system, const LibraryOptions()));
  });

  testWidgets('SET-1 times are chosen in seconds with a slider', (tester) async {
    await open(tester);
    expect(find.text('1.5 s'), findsOneWidget);
    expect(find.text('3 s'), findsOneWidget);
    expect(find.textContaining('1500'), findsNothing);
    await tester.drag(find.byType(Slider).at(1), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(find.text('Never'), findsOneWidget);
    expect(settings.toolbarDelay, isNull);
  });

  testWidgets('22 theme and videos are changed at once', (tester) async {
    await open(tester);
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(settings.theme, AppTheme.dark);
    await tester.tap(find.text('Show videos'));
    await tester.pumpAndSettle();
    expect(settings.library.showVideos, isFalse);
  });

  testWidgets('CAM-4 shows the folders found and lets the user add and remove some', (tester) async {
    await open(tester);
    await tester.tap(find.text('Camera folders'));
    await tester.pumpAndSettle();
    final camera = tester.getTopLeft(find.text('DCIM/Camera')).dy;
    expect(camera, lessThan(tester.getTopLeft(find.text('Pictures')).dy));
    expect(find.text('9 photos and videos'), findsOneWidget);
    expect(find.text('1 photo or video\nFound automatically'), findsOneWidget);
    await tester.tap(find.text('Pictures'));
    await tester.tap(find.text('DCIM/Camera'));
    await tester.pumpAndSettle();
    final folders = await photos.folders();
    expect(folders.map(settings.library.isInCameraTab), [true, false]);
  });

  testWidgets('SET-3 a rebuild warns first, and tells its start and end', (tester) async {
    await open(tester);
    await tester.tap(find.text('Rebuild media database'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(photos.rebuilds, 0);
    await tester.tap(find.text('Rebuild media database'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rebuild'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(photos.rebuilds, 1);
    expect(find.text('Reading all photos again …'), findsOneWidget);
    photos.rebuilt.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('All photos were read again in'), findsOneWidget);
  });
}
