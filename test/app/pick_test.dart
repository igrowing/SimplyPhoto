import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/pick_screen.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/map/map_picker_screen.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

import '../fakes.dart';
import 'fake_services.dart';

void main() {
  late FakePhotos photos;
  late FakeRequests requests;
  late MemorySettings memory;
  late FakeMap map;
  late AppServices services;

  setUp(() {
    photos = FakePhotos(5)
      ..videos = {}
      ..contents = [folderContent('Pictures/Pets', images: 5)];
    memory = MemorySettings();
    map = FakeMap();
  });

  Future<void> start(WidgetTester tester, AppRequest? request) async {
    requests = FakeRequests(request);
    services = await fakeServices(photos, requests: requests, memory: memory, map: map);
    await tester.pumpWidget(
      SimplyPhotoApp(
        services: Future.value(services),
        home: (services) => PickHome(services: services),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    // The mark of a chosen photo lies above it.
    await tester.tap(finder, warnIfMissed: false);
    await tester.pumpAndSettle();
  }

  bool canFinish(WidgetTester tester) => tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

  Finder photo(int number) =>
      find.byWidgetPredicate((widget) => widget is PhotoPreview && widget.entry.id.value == number);

  testWidgets('GAL-33 of a single photo another choice replaces the first', (tester) async {
    await start(tester, const PickPhotos());
    expect(find.text('Choose a photo'), findsOneWidget);
    expect(canFinish(tester), isFalse);
    await tap(tester, photo(1));
    await tap(tester, photo(3));
    // The photo is chosen, not opened (GAL-8).
    expect(find.byType(ViewerScreen), findsNothing);
    await tap(tester, find.text('OK'));
    expect(requests.answers, [
      [(await photos.address(const PhotoId(3))).uri],
    ]);
  });

  testWidgets('GAL-33 all of several chosen photos are returned', (tester) async {
    await start(tester, const PickPhotos(isMultiple: true));
    expect(find.text('Choose photos'), findsOneWidget);
    for (final number in [4, 1, 2]) {
      await tap(tester, photo(number));
    }
    expect(find.text('3 selected'), findsOneWidget);
    await tap(tester, photo(1));
    await tap(tester, find.text('OK'));
    expect(requests.answers, [
      [(await photos.address(const PhotoId(4))).uri, (await photos.address(const PhotoId(2))).uri],
    ]);
  });

  testWidgets('GAL-33 too many photos lead to a message', (tester) async {
    await start(tester, const PickPhotos(isMultiple: true));
    requests.most = 1;
    await tap(tester, photo(1));
    await tap(tester, photo(2));
    await tap(tester, find.text('OK'));
    expect(find.textContaining('At most 1 '), findsOneWidget);
    expect(requests.answers, isEmpty);
  });

  testWidgets('TAB-8, 3.6 choosing photos has the tabs Camera and Albums, and search and order only', (tester) async {
    await start(tester, const PickPhotos());
    expect([for (final tab in tester.widgetList<Tab>(find.byType(Tab))) tab.text], ['Camera', 'Albums']);
    expect(
      [for (final button in tester.widgetList<ToolbarButton>(find.byType(ToolbarButton))) button.label],
      ['Search', 'Date'],
    );
    await tap(tester, find.text('Albums'));
    expect(find.byType(FloatingActionButton).hitTestable(), findsNothing);
    await tester.longPress(find.byType(AlbumTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNothing);
    await tap(tester, find.byType(AlbumTile).first);
    await tap(tester, photo(2).hitTestable());
    await tap(tester, find.text('OK'));
    expect(requests.answers, hasLength(1));
  });

  testWidgets('COL-25 all albums can be shown, and Back returns before it gives up', (tester) async {
    photos.contents = [for (var i = 1; i <= 9; i++) folderContent('Pictures/Album $i', images: i)];
    await start(tester, const PickPhotos());
    await tap(tester, find.text('Albums'));
    await tap(tester, find.textContaining('Other albums ('));
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(find.text('Albums'), findsOneWidget);
    expect(requests.answers, isEmpty);
  });

  testWidgets('COL-26, GAL-33 a swipe leads to the next album and keeps the chosen photos', (tester) async {
    photos.contents = [folderContent('Pictures/Pets', images: 9), folderContent('Pictures/Birds', images: 4)];
    await start(tester, const PickPhotos(isMultiple: true));
    await tap(tester, find.text('Albums'));
    await tap(tester, find.widgetWithText(AlbumTile, 'Pets'));
    await tap(tester, photo(2).hitTestable());
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.textContaining('Birds ('), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
  });

  testWidgets('TAB-5 Back leads to the tab before, and gives up only in the first one', (tester) async {
    await start(tester, const PickPosition(null));
    for (final tab in ['Camera', 'Albums']) {
      await tap(tester, find.text(tab));
    }
    final tabs = tester.widget<TabBar>(find.byType(TabBar)).controller;
    for (final index in [1, 0]) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect((tabs?.index, requests.cancelled), (index, 0));
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(requests.cancelled, 1);
  });

  testWidgets('NAV-2, GAL-33 Back at the bottom and Cancel give up', (tester) async {
    await start(tester, const PickPhotos());
    await tap(tester, find.text('Albums'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(requests.cancelled, 0);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(requests.cancelled, 1);
    await tap(tester, find.text('Cancel'));
    expect(requests.cancelled, 2);
    expect(requests.answers, isEmpty);
  });

  testWidgets('25.1 only photos of the wanted kind are offered', (tester) async {
    await start(tester, const PickPhotos(mimeTypes: ['image/png']));
    expect(photos.options.mimeTypes, ['image/png']);
  });

  testWidgets('GAL-32 the order and the search are remembered for choosing, apart from normal use', (tester) async {
    await memory.write('gallery.camera.order', const SortOrder(SortField.name, descending: false).encode());
    await memory.write('gallery.picking.order', const SortOrder(SortField.size, descending: false).encode());
    await memory.write('gallery.picking.search', 'dog');
    await start(tester, const PickPhotos());
    expect(photos.orders.last.field, SortField.size);
    expect(find.textContaining('dog'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(requests.cancelled, 0);
    expect(await memory.read('gallery.picking.search'), isEmpty);
  });

  testWidgets('GAL-34, MAP-23 a point of the map is returned with its zoom', (tester) async {
    await start(tester, const PickPosition(GeoPosition(43.32, 11.33, zoom: 12)));
    expect([for (final tab in tester.widgetList<Tab>(find.byType(Tab))) tab.text], ['Map', 'Camera', 'Albums']);
    expect(find.byType(MapPickerScreen), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    await tap(tester, find.text('OK'));
    expect(requests.answers, [startsWith('geo:43.320000,11.330000')]);
    expect(requests.answers.single, contains('z=12'));
  });

  testWidgets('GAL-34 the position of a photo is returned, one without is not chosen', (tester) async {
    photos.metadata[2] = const PhotoMetadata(latitude: 43.32, longitude: 11.33);
    await start(tester, const PickPosition(null));
    await tap(tester, find.text('Camera'));
    await tap(tester, photo(1));
    expect(canFinish(tester), isFalse);
    expect(find.byType(SnackBar), findsOneWidget);
    await tap(tester, photo(2));
    await tap(tester, find.text('OK'));
    expect(requests.answers, [startsWith('geo:43.320000,11.330000')]);
  });

  testWidgets('EXT-2 without a request nothing is chosen', (tester) async {
    await start(tester, null);
    expect(requests.cancelled, 1);
  });
}
