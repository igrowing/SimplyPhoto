import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/map/map_controller.dart';
import 'package:simplyphoto/features/map/map_picker_screen.dart';
import 'package:simplyphoto/features/map/map_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/shared/map_memory_store.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late FakePlaces places;
  late FakeLocation location;
  late FakeMap map;
  late FakeActions actions;
  late FakeViews views;
  Object? result;

  /// Three photos in Siena, one in Rome, and one without a position.
  setUp(() {
    photos = FakePhotos(5);
    for (var id = 1; id <= 3; id++) {
      photos.metadata[id] = PhotoMetadata(latitude: 43.32 + id * 1e-6, longitude: 11.33);
    }
    photos.metadata[4] = const PhotoMetadata(latitude: 41.9, longitude: 12.5);
    places = FakePlaces();
    location = FakeLocation();
    map = FakeMap();
    actions = FakeActions();
    views = FakeViews();
    result = 'open';
  });

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  void useScreen(WidgetTester tester, [Size size = const Size(400, 800)]) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<void> open(
    WidgetTester tester, {
    PhotoSource source = const FilteredPhotos(PhotoFilter()),
    bool isShown = true,
  }) async {
    useScreen(tester);
    await tester.pumpWidget(
      app(
        Scaffold(
          resizeToAvoidBottomInset: false,
          body: MapView(
            photos: photos,
            places: places,
            location: location,
            surface: map,
            actions: actions,
            views: views,
            source: source,
            isShown: isShown,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Longer than the map needs to come to rest.
  Future<void> rest(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
  }

  PhotoArea shownArea(WidgetTester tester) {
    final size = tester.getSize(find.byKey(const ValueKey('map')));
    return (map.camera ?? fail('no map')).areaOn(width: size.width, height: size.height);
  }

  bool contains(PhotoArea area, double latitude, double longitude) =>
      latitude > (area.south ?? 90) &&
      latitude < (area.north ?? -90) &&
      longitude > (area.west ?? 180) &&
      longitude < (area.east ?? -180);

  group('photo map', () {
    testWidgets('MAP-6, MAP-8, MAP-10 opens with all photos, and a pin opens exactly its photos', (tester) async {
      await open(tester);
      expect(contains(shownArea(tester), 43.32, 11.33), isTrue);
      expect(contains(shownArea(tester), 41.9, 12.5), isTrue);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      await tester.tap(find.text('3'));
      expect(views.calls, ['gallery: 1 2 3']);
    });

    testWidgets('MAP-9 the pins follow 0.2 s after the map came to rest', (tester) async {
      await open(tester);
      map.view?.onCamera(const MapCamera(latitude: 42, longitude: 12, zoom: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('3'), findsOneWidget);
      await rest(tester);
      expect(find.text('3'), findsNothing);
      expect(find.text('4'), findsOneWidget);
    });

    testWidgets('COL-17, MAP-28 no map before it is chosen, and none in the background', (tester) async {
      await open(tester, isShown: false);
      expect(map.starts, 0);
      await open(tester);
      expect(map.starts, 1);
      expect(map.view?.isPaused, isFalse);
      await open(tester, isShown: false);
      expect(map.starts, 1);
      expect(map.view?.isPaused, isTrue);
    });

    testWidgets('COL-21 the map as a tab has no arrow back', (tester) async {
      await open(tester);
      expect(find.byTooltip('Back'), findsNothing);
    });

    testWidgets('MAP-7 a message says that no photo has a position', (tester) async {
      photos.metadata.clear();
      await open(tester);
      expect(find.text('None of these photos has a position.'), findsOneWidget);
      expect(contains(shownArea(tester), 48, 10), isTrue);
    });

    testWidgets('MAP-6 rotation keeps the view', (tester) async {
      await open(tester);
      map.view?.onCamera(const MapCamera(latitude: 42, longitude: 12, zoom: 8));
      useScreen(tester, const Size(800, 400));
      await rest(tester);
      expect(map.starts, 1);
      expect(map.camera, isNotNull);
      expect(find.byKey(const ValueKey('map')), findsOneWidget);
    });

    testWidgets('COL-21, MAP-2 only one button, and the credit beside it', (tester) async {
      await open(tester);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      final credit = tester.getRect(find.textContaining('OpenFreeMap ©'));
      final button = tester.getRect(find.byType(FloatingActionButton));
      expect(credit.overlaps(button), isFalse);
      await tester.tap(find.textContaining('OpenFreeMap ©'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('map data and its license'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['page https://www.openstreetmap.org/copyright']);
    });

    testWidgets('MAP-11 a long press shows what can be done with the photos', (tester) async {
      await open(tester);
      await tester.longPress(find.text('3'));
      await tester.pumpAndSettle();
      expect(find.text('3 photos and videos'), findsOneWidget);
      await tester.tap(find.text('Open in another map app'));
      await tester.pumpAndSettle();
      expect(actions.calls.single, startsWith('map app 43.3'));
      await tester.longPress(find.text('3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Full screen'));
      await tester.pumpAndSettle();
      expect(views.calls, ['viewer: 1 2 3']);
      await tester.longPress(find.text('3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zoom to these photos'));
      await tester.pumpAndSettle();
      expect(map.camera?.zoom, 15);
      expect(map.camera?.latitude, closeTo(43.32, 0.001));
    });

    testWidgets('MAP-1, MAP-5 a message says that images are missing, and goes by itself', (tester) async {
      await open(tester);
      final message = find.textContaining('Some map images cannot be loaded');
      map.view?.onFailed(isOnline: false);
      await tester.pump();
      expect(message, findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      // The map stops waiting, but the images are still missing.
      map.view?.onLoaded(isOnline: false);
      await tester.pump();
      expect(message, findsOneWidget);
      map.view?.onLoaded(isOnline: true);
      await tester.pump();
      expect(message, findsNothing);
      // The phone is online, but the server does not answer.
      map.view?.onFailed(isOnline: true);
      map.view?.onLoaded(isOnline: true);
      await tester.pump();
      expect(message, findsOneWidget);
      map.view?.onImage();
      await tester.pump();
      expect(message, findsNothing);
    });

    testWidgets('a phone that cannot draw the map gets a message', (tester) async {
      map.isPossible = false;
      await open(tester);
      expect(map.starts, 0);
      expect(find.text('The graphics of this phone cannot draw the map.'), findsOneWidget);
    });
  });

  group('place search', () {
    testWidgets('MAP-13, MAP-16 suggests while typing and moves the map', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'ro');
      await tester.pumpAndSettle();
      expect(find.text('Rome'), findsOneWidget);
      expect(find.text('Lazio, Italy'), findsOneWidget);
      await tester.tap(find.text('Rome'));
      await tester.pumpAndSettle();
      expect(map.camera?.latitude, closeTo(41.9, 0.01));
      expect(find.text('Rome, Lazio, Italy'), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);
    });

    testWidgets('MAP-13, MAP-17 the search key takes the first, or repeats a text that is not found', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'Atlantis');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('No place called “Atlantis” was found.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Siena');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(map.camera?.latitude, closeTo(43.32, 0.01));
    });
  });

  group('my location', () {
    Future<void> tapButton(WidgetTester tester) async {
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pump();
    }

    testWidgets('PRM-7, MAP-18 the phone is asked only after a tap, and the map zooms in', (tester) async {
      await open(tester);
      expect(location.followers, isEmpty);
      await tapButton(tester);
      location.followers.single.add(const LocationSearching());
      await tester.pumpAndSettle();
      expect(find.text('Looking for your position …'), findsOneWidget);
      location.followers.single.add(const LocationFound(48.1, 11.5));
      await tester.pumpAndSettle();
      expect(map.camera, const MapCamera(latitude: 48.1, longitude: 11.5, zoom: 15));
      // The next positions move the dot, not the map.
      location.followers.single.add(const LocationFound(48.2, 11.5));
      await tester.pumpAndSettle();
      expect(map.camera?.latitude, 48.1);
    });

    testWidgets('MAP-18 the position is followed only while the map is seen', (tester) async {
      await open(tester);
      await tapButton(tester);
      location.followers.single.add(const LocationFound(48.1, 11.5));
      await tester.pumpAndSettle();
      expect(location.isFollowed, isTrue);
      await open(tester, isShown: false);
      expect(location.isFollowed, isFalse);
      await open(tester);
      expect(location.isFollowed, isTrue);
      expect(location.followers, hasLength(2));
    });

    testWidgets('MAP-19 a refused permission and a switched off location have their own messages', (tester) async {
      await open(tester);
      await tapButton(tester);
      location.followers.last.add(const LocationRefused());
      await tester.pumpAndSettle();
      expect(find.textContaining('may not use your location'), findsOneWidget);
      // The user is not asked again without a tap.
      await open(tester, isShown: false);
      await open(tester);
      expect(location.followers, hasLength(1));
      // The message lies over the button.
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tapButton(tester);
      location.followers.last.add(const LocationOff());
      await tester.pumpAndSettle();
      expect(find.text('Location is switched off on this phone.'), findsOneWidget);
    });
  });

  group('labels', () {
    const filter = PhotoFilter(words: 'cat', withTags: ['Pets', favoriteTag]);

    testWidgets('MAP-20, MAP-21 a label removes its condition, and undoes that for 6 seconds', (tester) async {
      await open(tester, source: const FilteredPhotos(filter));
      final before = map.camera;
      expect(find.byIcon(Icons.sell_outlined), findsOneWidget);
      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);
      PhotoFilter? asked() => switch (photos.sources.last) {
        FilteredPhotos(:final filter) => filter,
        _ => null,
      };

      await tester.tap(find.text('Pets'));
      await tester.pump();
      expect(asked(), const PhotoFilter(words: 'cat', withTags: [favoriteTag]));
      expect(find.text('Pets'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(asked(), filter);
      await tester.tap(find.text('Pets'));
      await tester.pump(const Duration(seconds: 7));
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Pets'), findsNothing);
      expect(find.text('cat'), findsOneWidget);
      expect(map.camera, before);
    });
  });

  group('map picker', () {
    late MemorySettings store;

    setUp(() => store = MemorySettings());

    Future<void> pick(WidgetTester tester, {bool isArea = false, (double, double)? position, PhotoArea? area}) async {
      useScreen(tester);
      Future<PhotoFilter?> editFilter(BuildContext context, PhotoFilter filter) async =>
          const PhotoFilter(words: 'cat');
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              child: const Text('open'),
              onPressed: () async => result = await Navigator.of(context).push<Object?>(
                MaterialPageRoute(
                  builder: (_) => isArea
                      ? MapPickerScreen.area(
                          photos: photos,
                          places: places,
                          location: location,
                          surface: map,
                          actions: actions,
                          views: views,
                          store: MapMemoryStore(store),
                          editFilter: editFilter,
                          area: area,
                        )
                      : MapPickerScreen.point(
                          photos: photos,
                          places: places,
                          location: location,
                          surface: map,
                          actions: actions,
                          views: views,
                          store: MapMemoryStore(store),
                          editFilter: editFilter,
                          position: position,
                          edited: const [PhotoId(5)],
                        ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> ok(WidgetTester tester) async {
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    testWidgets('MAP-23, MAP-25 a tap chooses a point, and the next time the map opens there', (tester) async {
      await pick(tester);
      // All of Europe at first.
      expect(contains(shownArea(tester), 40, -4), isTrue);
      expect(contains(shownArea(tester), 60, 25), isTrue);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      await map.moveTo(const MapCamera(latitude: 50, longitude: 10, zoom: 9), isAnimated: false);
      await rest(tester);
      await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('map'))));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.bySemanticsLabel('Chosen position'), findsOneWidget);
      await ok(tester);
      final chosen = result is ChosenPoint ? result! as ChosenPoint : fail('nothing chosen');
      expect(chosen.latitude, closeTo(50, 0.001));
      expect(chosen.longitude, closeTo(10, 0.001));
      expect(chosen.zoom, 9);
      await pick(tester);
      expect(map.camera, const MapCamera(latitude: 50, longitude: 10, zoom: 9));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('MAP-23 a pin gives the exact position of its photo', (tester) async {
      await pick(tester, position: (41.9, 12.497));
      await tester.tap(find.text('1'));
      await tester.pump();
      await ok(tester);
      expect(result, (latitude: 41.9, longitude: 12.5, zoom: 14.0));
    });

    testWidgets('EDT-9 the edited photos and the last positions are marked', (tester) async {
      photos.metadata[5] = const PhotoMetadata(latitude: 48.005, longitude: 11);
      await MapMemoryStore(store).write(const MapMemory().using((48.0, 11.004)));
      await pick(tester, position: (48.0, 11.0));
      expect(find.bySemanticsLabel('Position used before'), findsNWidgets(2));
      final centre = tester.getCenter(find.byKey(const ValueKey('map')));
      final marker = find.bySemanticsLabel('Position used before').evaluate().map((e) {
        final box = e.renderObject;
        return box is RenderBox ? box.localToGlobal(box.size.center(Offset.zero)) : Offset.zero;
      });
      await tester.tapAt(marker.firstWhere((place) => place.dx > centre.dx + 10));
      await tester.pump(const Duration(milliseconds: 400));
      await ok(tester);
      expect(result, (latitude: 48.0, longitude: 11.004, zoom: 14.0));
    });

    testWidgets('MAP-24 the visible part is the area', (tester) async {
      await pick(tester, isArea: true, area: const PhotoArea(south: 41, north: 44, west: 10, east: 13));
      final area = shownArea(tester);
      expect(contains(area, 41.05, 10.05), isTrue);
      expect(contains(area, 43.95, 12.95), isTrue);
      await ok(tester);
      expect(result, area);
    });

    testWidgets('MAP-26, FIL-9 the pins have a filter of their own, and the photos in view open', (tester) async {
      await pick(tester, isArea: true);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsWidgets);
      await tester.tap(find.text('Photos in view: gallery'));
      await tester.pumpAndSettle();
      expect(views.calls, ['gallery: 1 2 3 4']);
      photos.filtered = [4];
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Filter'));
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);
      expect(find.text('cat'), findsOneWidget);
      await ok(tester);
      expect((await MapMemoryStore(store).read()).filter, const PhotoFilter(words: 'cat'));
    });
  });

  test('MAP-25 a damaged memory is not used', () async {
    final store = MemorySettings()..values['mapPicker'] = '{"version": 1, "latitude": 900}';
    expect((await MapMemoryStore(store).read()).camera, isNull);
  });

  test('MAP-6 photos that come later move the map once', () async {
    photos.metadata.clear();
    final controller = PhotoMapController(
      photos: photos,
      places: places,
      location: location,
      source: const FilteredPhotos(PhotoFilter()),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final view = controller.layOut(const Size(400, 400));
    controller.attach(map);
    photos.metadata[1] = const PhotoMetadata(latitude: -33, longitude: 151);
    await controller.load();
    expect(view?.latitude, greaterThan(40));
    expect(map.camera?.latitude, closeTo(-33, 0.01));
  });
}
