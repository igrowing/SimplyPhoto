import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/app/pinned_commands.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/editor/properties_screen.dart';
import 'package:simplyphoto/features/filter/filter_screen.dart';
import 'package:simplyphoto/features/map/map_view.dart';
import 'package:simplyphoto/features/search/search_screen.dart';
import 'package:simplyphoto/features/settings/settings_screen.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

import '../fakes.dart';
import 'fake_services.dart';

void main() {
  late FakePhotos photos;
  late FakePinning pinning;
  late FakeActions actions;
  late AppServices services;

  Future<void> start(WidgetTester tester, {bool isPinned = false}) async {
    photos = FakePhotos(40)
      ..videos = {}
      ..contents = [folderContent('Pictures/Pets', images: 40)];
    for (final id in photos.ids) {
      photos.metadata[id] = const PhotoMetadata(latitude: 43.32, longitude: 11.33);
    }
    pinning = FakePinning();
    actions = FakeActions();
    services = await fakeServices(photos, pinning: pinning, actions: actions);
    await tester.pumpWidget(SimplyPhotoApp(services: Future.value(services)));
    await tester.pumpAndSettle();
    if (!isPinned) return;
    pinning.pin(isPinned: true);
    await tester.pumpAndSettle();
  }

  Future<void> pin(WidgetTester tester, {bool isPinned = true}) async {
    pinning.pin(isPinned: isPinned);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  List<String> buttons(WidgetTester tester, {Finder? within}) => [
    for (final button in tester.widgetList<ToolbarButton>(
      within == null ? find.byType(ToolbarButton) : find.descendant(of: within, matching: find.byType(ToolbarButton)),
    ))
      button.label,
  ];

  List<String?> menu(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      if (tile.title case Text(:final data)) data,
  ];

  /// Leaves the viewer without a waiting timer.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  }

  testWidgets('PIN-1, PIN-4 the gallery adapts at once, and back again', (tester) async {
    await start(tester);
    expect(buttons(tester), ['Slideshow', 'Search', 'Map', 'Date', 'More']);
    await pin(tester);
    expect(buttons(tester), ['Slideshow', 'Date', 'More']);
    await tap(tester, find.text('More'));
    expect(menu(tester), ['About/How-to', 'How to unpin']);
    // The menu has no meaning any more.
    await pin(tester, isPinned: false);
    expect(menu(tester), isEmpty);
    expect(buttons(tester), ['Slideshow', 'Search', 'Map', 'Date', 'More']);
  });

  testWidgets('TAB-8 there is no map while pinned, and the tab is Camera then', (tester) async {
    await start(tester);
    await tap(tester, tabNamed('Map'));
    expect(find.byType(MapView), findsOneWidget);
    await pin(tester);
    expect(find.byType(MapView), findsNothing);
    expect(find.byType(Tab), findsNWidgets(2));
    expect(find.byType(PhotoPreview), findsWidgets);
    await tap(tester, tabNamed('Albums'));
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.byType(AlbumTile), findsWidgets);
    await pin(tester, isPinned: false);
    expect(find.byType(Tab), findsNWidgets(MainTab.values.length));
    expect(find.byType(AlbumTile), findsWidgets);
    await tap(tester, tabNamed('Map'));
    expect(find.byType(MapView), findsOneWidget);
  });

  testWidgets('TAB-3, PIN-1 the gallery keeps its place when the app is pinned', (tester) async {
    await start(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    double offset() => tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller?.offset ?? -1;
    final before = offset();
    expect(before, greaterThan(100));
    await pin(tester);
    expect(offset(), before);
    await pin(tester, isPinned: false);
    expect(offset(), before);
  });

  testWidgets('SEL-6, GAL-14 pinning ends selecting, and neither a long press nor a star does anything', (
    tester,
  ) async {
    await start(tester);
    await tester.longPress(find.byType(PhotoPreview).first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await pin(tester);
    expect(find.text('1 selected'), findsNothing);
    expect(find.byType(TabBar), findsOneWidget);
    await tester.longPress(find.byType(PhotoPreview).first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsNothing);
    final photo = tester.getRect(find.byType(PhotoPreview).first);
    await tester.longPressAt(photo.bottomLeft + const Offset(16, -16));
    await tester.pumpAndSettle();
    expect(buttons(tester), ['Slideshow', 'Date', 'More']);
    expect(photos.metadataChanges, isEmpty);
  });

  testWidgets('PIN-3, PIN-4 albums can be opened, but not changed', (tester) async {
    await start(tester, isPinned: true);
    await tap(tester, tabNamed('Albums'));
    expect(find.text('Search'), findsNothing);
    expect(find.byTooltip('New album'), findsNothing);
    await tester.longPress(find.widgetWithText(AlbumTile, 'Pets'));
    await tester.pumpAndSettle();
    expect(menu(tester), isEmpty);
    expect(find.textContaining('selected'), findsNothing);
    expect(buttons(tester), ['Number', 'More']);
    await tap(tester, find.text('More'));
    expect(menu(tester), ['About/How-to', 'How to unpin']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(AlbumTile, 'Pets'));
    expect(find.text('Pets (40)'), findsOneWidget);
    expect(buttons(tester), ['Slideshow', 'Date', 'More']);
  });

  testWidgets('PIN-3, PIN-4, DET-6 the viewer shows the details without position and place', (tester) async {
    Finder inViewer(Finder finder) => find.descendant(of: find.byType(ViewerScreen), matching: finder);
    await start(tester);
    await tap(tester, find.byType(PhotoPreview).first);
    await tap(tester, inViewer(find.text('More')));
    await tap(tester, find.text('Details'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Siena'), findsOneWidget);
    await pin(tester);
    expect(find.byType(ViewerScreen), findsOneWidget);
    expect(inViewer(find.textContaining('jpg')), findsOneWidget);
    expect(find.textContaining('Siena'), findsNothing);
    expect(find.textContaining('43.32'), findsNothing);
    expect(buttons(tester, within: find.byType(ViewerScreen)), ['Slideshow', 'More']);
    await tap(tester, inViewer(find.text('More')));
    expect(menu(tester), ['Details', 'About/How-to', 'How to unpin']);
    await leave(tester);
  });

  testWidgets('PIN-2, 31.13 no position is seen when scrolling photos sorted by place', (tester) async {
    await start(tester);
    photos.value = const PlaceValue(43.32, 11.33, name: 'Siena');
    await tap(tester, find.text('Date'));
    await tap(tester, find.text('Place'));
    Future<void> scroll() async {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await tester.pump();
      await tester.pump();
    }

    await scroll();
    expect(find.text('Siena'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await pin(tester);
    await scroll();
    expect(find.text('Siena'), findsNothing);
    expect(find.textContaining('/ 40'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });

  testWidgets('PIN-3 nothing can be restored or deleted in the recycle bin', (tester) async {
    await start(tester);
    photos.bin.addAll({1: 4000000000, 2: 4000000000});
    photos.changed.add(null);
    await tap(tester, tabNamed('Albums'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(AlbumTile, 'Recycle bin'));
    expect(buttons(tester), ['Empty recycle bin']);
    await pin(tester);
    expect(buttons(tester), ['More']);
  });

  testWidgets('PIN-4 the way to unpin is explained for this phone', (tester) async {
    await start(tester, isPinned: true);
    for (final usesGestures in [true, false]) {
      pinning.usesGestures = usesGestures;
      await tap(tester, find.text('More'));
      await tap(tester, find.text('How to unpin'));
      expect(find.textContaining('swipe up'), usesGestures ? findsOneWidget : findsNothing);
      expect(find.textContaining('Back and Overview'), usesGestures ? findsNothing : findsOneWidget);
      await tap(tester, find.text('OK'));
    }
    await tap(tester, find.text('More'));
    await tap(tester, find.text('How to unpin'));
    await pin(tester, isPinned: false);
    expect(find.byType(AlertDialog), findsNothing);
  });

  group('PIN-5 closes', () {
    Future<void> check(WidgetTester tester, Type screen) async {
      expect(find.byType(screen), findsOneWidget);
      await pin(tester);
      expect(find.byType(screen, skipOffstage: false), findsNothing);
      expect(find.byType(MainScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      // It does not come back.
      await pin(tester, isPinned: false);
      expect(find.byType(screen, skipOffstage: false), findsNothing);
    }

    testWidgets('the search', (tester) async {
      await start(tester);
      await tap(tester, find.text('Search'));
      await check(tester, SearchScreen);
    });

    testWidgets('FIL-8 the filter', (tester) async {
      await start(tester);
      await tap(tester, find.text('More'));
      await tap(tester, find.text('Filter'));
      await check(tester, FilterScreen);
    });

    testWidgets('the settings with a dialog over them', (tester) async {
      await start(tester);
      await tap(tester, find.text('More'));
      await tap(tester, find.text('Settings'));
      await tap(tester, find.text('Theme'));
      await check(tester, SettingsScreen);
    });

    testWidgets('the editor with its question about changes', (tester) async {
      await start(tester);
      await tester.longPress(find.byType(PhotoPreview).first);
      await tester.pumpAndSettle();
      await tap(tester, find.text('More'));
      await tap(tester, find.text('Edit properties'));
      await tester.enterText(find.byType(TextField).first, 'Changed');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await check(tester, PropertiesScreen);
      expect(photos.metadataChanges, isEmpty);
    });

    testWidgets('the menu, whose commands are not for a guest', (tester) async {
      await start(tester);
      await tap(tester, find.text('More'));
      expect(menu(tester), contains('Settings'));
      await pin(tester);
      expect(menu(tester), isEmpty);
    });
  });

  testWidgets('PIN-5 a screen that is opened later does not open', (tester) async {
    await start(tester, isPinned: true);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    Object? answer = 'none yet';
    unawaited(
      navigator.push<Object?>(MaterialPageRoute(builder: (_) => const Text('secret'))).then((value) => answer = value),
    );
    await tester.pumpAndSettle();
    expect(find.text('secret', skipOffstage: false), findsNothing);
    expect(answer, isNull);
  });

  testWidgets('PIN-3 a message loses its buttons', (tester) async {
    await start(tester);
    await tester.longPress(find.byType(PhotoPreview).first);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Delete'));
    await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(find.text('Undo'), findsOneWidget);
    await pin(tester);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('PIN-3 a running task cannot be cancelled by a guest', (tester) async {
    await start(tester);
    final gate = Completer<void>();
    photos.beforeChange = () => gate.future;
    await tester.longPress(find.byType(PhotoPreview).first);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Fav./Tags'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SnackBarAction, 'Cancel'), findsOneWidget);
    await pin(tester);
    expect(find.widgetWithText(SnackBarAction, 'Cancel'), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    await pin(tester, isPinned: false);
    expect(find.widgetWithText(SnackBarAction, 'Cancel'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('31.13 no command does anything while pinned', (tester) async {
    await start(tester, isPinned: true);
    final inner = FakeCommands();
    final commands = PinnedCommands(inner, services.pinned);
    final context = tester.element(find.byType(MainScreen));
    const ids = [PhotoId(1)];
    Future<List<bool>> all() => Future.wait([
      commands.share(context, ids),
      commands.toggleFavourite(context, ids),
      commands.setTags(context, ids),
      commands.editProperties(context, ids),
      commands.copy(context, ids),
      commands.move(context, ids),
      commands.rename(context, ids.first),
      commands.delete(context, ids),
      commands.restore(context, ids),
      commands.erase(context, ids),
      commands.showInMap(context, ids).then((_) => false),
    ]);
    expect(await all(), everyElement(isFalse));
    expect(inner.calls, isEmpty);
    await pin(tester, isPinned: false);
    expect((await all()).where((isDone) => isDone), hasLength(10));
    expect(inner.calls, hasLength(11));
  });
}
