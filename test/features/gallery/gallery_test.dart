import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/gallery_view.dart';
import 'package:simplyphoto/features/gallery/photo_grid.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/motion_badge.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/selected_mark.dart';
import 'package:simplyphoto/shared/top_line.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late MemorySettings settings;
  late AppSettings appSettings;
  late PhotoStars stars;
  late FakeCommands commands;
  final opened = <String>[];

  setUp(() async {
    photos = FakePhotos(400);
    settings = MemorySettings();
    appSettings = await AppSettings.load(settings);
    opened.clear();
    stars = PhotoStars(photos);
    commands = FakeCommands();
  });

  Widget gallery(GalleryController controller) => GalleryView(
    controller: controller,
    photos: photos,
    settings: appSettings,
    stars: stars,
    commands: commands,
    onOpen: (index) => opened.add('open $index'),
    onSlideshow: (index) => opened.add('slideshow $index'),
    onSearch: () => opened.add('search'),
    onMap: () => opened.add('map'),
    onFilter: () => opened.add('filter'),
    onSettings: () => opened.add('settings'),
    onAbout: () {},
    empty: const Text('empty'),
  );

  Future<GalleryController> open(
    WidgetTester tester, {
    Size size = const Size(400, 800),
    TextDirection direction = TextDirection.ltr,
    double textScale = 1,
    String? heading,
    PhotoSource source = const CameraPhotos(),
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    final controller = GalleryController(photos: photos, settings: settings, source: source, settingsKey: 'camera');
    addTearDown(controller.dispose);
    unawaited(controller.load());
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: direction, child: child ?? const SizedBox()),
        ),
        home: Scaffold(
          body: Column(
            children: [
              if (heading != null) HeadingLine(name: heading, content: controller, onBack: () => opened.add('back')),
              Expanded(child: gallery(controller)),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  int columns(WidgetTester tester) {
    final delegate = tester.widget<SliverGrid>(find.byType(SliverGrid)).gridDelegate;
    return delegate is SliverGridDelegateWithFixedCrossAxisCount ? delegate.crossAxisCount : -1;
  }

  ScrollController scroll(WidgetTester tester) =>
      tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller ?? (throw StateError('no controller'));

  Future<void> pinch(WidgetTester tester, double from, double to) async {
    const centre = Offset(200, 400);
    final one = await tester.startGesture(centre - Offset(from / 2, 0), pointer: 7);
    final two = await tester.startGesture(centre + Offset(from / 2, 0), pointer: 8);
    for (var i = 1; i <= 10; i++) {
      final distance = from + (to - from) * i / 10;
      await one.moveTo(centre - Offset(distance / 2, 0));
      await two.moveTo(centre + Offset(distance / 2, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
  }

  /// Number of the photo in the middle of the screen.
  int photoAt(WidgetTester tester, Offset place) {
    for (var i = 1; i <= photos.ids.length; i++) {
      final found = find.byKey(ValueKey(i));
      if (found.evaluate().isNotEmpty && tester.getRect(found).inflate(3).contains(place)) return i;
    }
    return -1;
  }

  testWidgets('GAL-2 shows 2 columns in portrait, GAL-4 more when turned', (tester) async {
    await open(tester);
    expect(columns(tester), 2);
    tester.view.physicalSize = const Size(800, 400);
    await tester.pumpAndSettle();
    expect(columns(tester), 4);
  });

  testWidgets('GAL-5 turning keeps the photos in view', (tester) async {
    await open(tester);
    scroll(tester).jumpTo(5000);
    await tester.pumpAndSettle();
    final before = photoAt(tester, const Offset(10, 50));
    tester.view.physicalSize = const Size(800, 400);
    await tester.pumpAndSettle();
    expect(photoAt(tester, const Offset(10, 50)), closeTo(before, 4));
  });

  testWidgets('GAL-3 a pinch changes the columns, is remembered and keeps the photo under the fingers', (tester) async {
    await open(tester);
    scroll(tester).jumpTo(8000);
    await tester.pumpAndSettle();
    final before = photoAt(tester, const Offset(200, 400));
    await pinch(tester, 300, 150);
    expect(columns(tester), 4);
    expect(photoAt(tester, const Offset(200, 400)), closeTo(before, 4));
    expect(settings.values['gallery.camera.cellWidth'], isNotNull);
    await pinch(tester, 200, 204);
    expect(columns(tester), 4);
    await pinch(tester, 100, 390);
    expect(columns(tester), 1);
  });

  testWidgets('NFR-16, GAL-3 a pinch keeps the photo under the fingers in right-to-left languages', (tester) async {
    await open(tester, direction: TextDirection.rtl);
    scroll(tester).jumpTo(8000);
    await tester.pumpAndSettle();
    // The first photo of a row is at the right. Between two photos there is a gap, so not exactly in the middle.
    const place = Offset(300, 400);
    final before = photoAt(tester, place);
    final one = await tester.startGesture(place - const Offset(20, 0), pointer: 7);
    final two = await tester.startGesture(place + const Offset(20, 0), pointer: 8);
    for (var i = 1; i <= 10; i++) {
      await one.moveTo(place - Offset(20 + 8.0 * i, 0));
      await two.moveTo(place + Offset(20 + 7.0 * i, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    expect(columns(tester), 1);
    expect(photoAt(tester, place), before);
  });

  testWidgets('NFR-19 the number of columns can be chosen in the menu', (tester) async {
    await open(tester);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Columns'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopRight(find.byType(Slider)) + const Offset(-24, 24));
    await tester.pumpAndSettle();
    expect(columns(tester), 10);
  });

  testWidgets('GAL-28 sorts, reverses and remembers the order', (tester) async {
    await open(tester);
    expect(find.bySemanticsLabel('Sorted by Date, descending'), findsOneWidget);
    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Size'));
    await tester.pumpAndSettle();
    expect(photos.orders.last, const SortOrder(SortField.size, descending: false));
    expect(settings.values['gallery.camera.order'], 'size asc');
  });

  testWidgets('STA-1 opens with the order and cell size of the last use', (tester) async {
    settings.values.addAll({'gallery.camera.order': 'rating asc', 'gallery.camera.cellWidth': '100'});
    await open(tester);
    expect(photos.orders.single, const SortOrder(SortField.rating, descending: false));
    expect(columns(tester), 4);
  });

  testWidgets('LIB-7 new photos at the top do not move the photos in view', (tester) async {
    await open(tester);
    scroll(tester).jumpTo(5000);
    await tester.pumpAndSettle();
    final before = photoAt(tester, const Offset(10, 300));
    photos.ids = [401, 402, 403, 404, 405, 406, ...photos.ids];
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(photoAt(tester, const Offset(10, 300)), before);
  });

  for (final direction in TextDirection.values) {
    testWidgets('GAL-15, GAL-16 the handle moves through all photos and shows a label, $direction', (tester) async {
      photos.value = DayValue(DateTime.utc(2024, 5, 17));
      await open(tester, direction: direction);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
      await tester.pump();
      final handle = tester.getRect(find.byKey(const ValueKey('fast-scroll')));
      expect(direction == TextDirection.ltr ? handle.right == 400 : handle.left == 0, isTrue);
      final drag = await tester.startGesture(handle.center);
      await drag.moveBy(const Offset(0, 30));
      await drag.moveBy(const Offset(0, 2000));
      await tester.pump();
      await tester.pump();
      expect(find.text('2024-05-17'), findsOneWidget);
      expect(scroll(tester).offset, scroll(tester).position.maxScrollExtent);
      await drag.up();
      await tester.pumpAndSettle(const Duration(seconds: 2));
    });
  }

  testWidgets('GAL-15 only the handle moves the photos, not the rest of the edge', (tester) async {
    await open(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
    final before = scroll(tester).offset;
    final handle = tester.getRect(find.byKey(const ValueKey('fast-scroll')));
    await tester.tapAt(Offset(390, handle.bottom + 200));
    await tester.pump();
    expect(scroll(tester).offset, before);
    // Grabbing the handle does not move it either, only moving it does.
    final grab = await tester.startGesture(handle.bottomCenter - const Offset(0, 2));
    await tester.pump();
    expect(scroll(tester).offset, before);
    await grab.up();
    // Elsewhere on the edge the finger scrolls the photos as anywhere.
    await tester.dragFrom(Offset(390, handle.bottom + 300), const Offset(0, -100));
    await tester.pump();
    expect(scroll(tester).offset, inInclusiveRange(before + 50, before + 150));
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });

  testWidgets('GAL-16 the label is beside the handle on any scroll, not only while the handle is dragged', (
    tester,
  ) async {
    photos.value = DayValue(DateTime.utc(2024, 5, 17));
    await open(tester);
    expect(find.text('2024-05-17'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
    await tester.pump();
    expect(find.text('2024-05-17'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });

  testWidgets('6.5 the last row can be scrolled above the toolbar', (tester) async {
    await open(tester);
    scroll(tester).jumpTo(scroll(tester).position.maxScrollExtent);
    await tester.pumpAndSettle();
    final last = tester.getRect(find.byKey(const ValueKey(400)));
    expect(last.bottom, lessThanOrEqualTo(tester.getRect(find.text('More')).top));
  });

  testWidgets('GAL-7 videos carry a badge, NFR-18 cells have a description', (tester) async {
    await open(tester);
    expect(find.text('1:05'), findsOneWidget);
    expect(find.bySemanticsLabel('Video 1 of 400'), findsOneWidget);
    expect(find.bySemanticsLabel('Photo 2 of 400'), findsOneWidget);
  });

  testWidgets('STA-2 says that photos are read, then that there are none', (tester) async {
    photos
      ..ids = []
      ..isReading = true;
    final controller = GalleryController(
      photos: photos,
      settings: settings,
      source: const CameraPhotos(),
      settingsKey: 'camera',
    );
    addTearDown(controller.dispose);
    unawaited(controller.load());
    await tester.pumpWidget(
      MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates, home: gallery(controller)),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Reading your photos'), findsOneWidget);
    photos.isReading = false;
    photos.changed.add(null);
    await tester.pumpAndSettle();
    expect(find.text('empty'), findsOneWidget);
  });

  testWidgets('3.6 the icons of the toolbar are in one line, also when a label needs two', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 700);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.bottomCenter,
          child: PhotoToolbar(
            buttons: [
              for (final label in ['Date', 'Copy/Move it', 'More', 'Hide', 'Search', 'Share'])
                ToolbarButton(icon: Icons.star, label: label, onPressed: () {}),
            ],
          ),
        ),
      ),
    );
    final heights = {
      for (final label in ['Date', 'Copy/Move it']) tester.getSize(find.text(label)).height,
    };
    expect(heights, hasLength(2), reason: 'one label needs two lines');
    final icons = find.byIcon(Icons.star);
    expect({for (var i = 0; i < 6; i++) tester.getTopLeft(icons.at(i)).dy}, hasLength(1));
  });

  testWidgets('3.6 the map button is between search and sort, and shows the whole gallery', (tester) async {
    await open(tester);
    final buttons = tester.widgetList<ToolbarButton>(find.byType(ToolbarButton));
    expect([for (final button in buttons) button.label], ['Slideshow', 'Search', 'Map', 'Date', 'More']);
    await tester.tap(find.text('Map'));
    expect(opened, ['map']);
  });

  testWidgets('NFR-20 large text does not overflow', (tester) async {
    await open(tester, size: const Size(320, 480), textScale: 2);
    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('GAL-8 a tap opens the photo, TAB-10 the toolbar starts a slideshow and opens the settings', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey(3)));
    scroll(tester).jumpTo(tester.getSize(find.byKey(const ValueKey(3))).height * 10 + 60);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Slideshow'));
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(opened, ['open 2', 'slideshow 20', 'settings']);
  });

  testWidgets('GAL-9 the gallery moves to the photo last seen in the viewer, if it is out of view', (tester) async {
    final controller = await open(tester);
    controller.showPhoto(const PhotoId(2));
    await tester.pumpAndSettle();
    expect(scroll(tester).offset, 0);
    controller.showPhoto(const PhotoId(300));
    await tester.pumpAndSettle();
    final place = tester.getRect(find.byKey(const ValueKey(300)));
    expect(place.top, greaterThanOrEqualTo(0));
    expect(place.bottom, lessThan(800 - 64));
  });

  testWidgets('GAL-1 the space between photos is a setting', (tester) async {
    await open(tester);
    double edge(int number, {required bool right}) {
      final place = tester.getRect(find.byKey(ValueKey(number)));
      return right ? place.right : place.left;
    }

    double gap() => edge(2, right: false) - edge(1, right: true);
    expect(gap(), 5);
    await appSettings.setPhotoGap(12);
    await tester.pumpAndSettle();
    expect(gap(), 12);
  });

  testWidgets('GAL-37 arrow, name and number stay above the photos, an arrow up leads to the first', (tester) async {
    final controller = await open(tester, heading: 'Pets', textScale: 1.5);
    final heading = find.text('Pets (400)');
    final place = tester.getRect(heading);
    expect(place.bottom, lessThan(tester.getTopLeft(find.byType(PhotoPreview).first).dy));
    expect(find.byTooltip('To the beginning'), findsNothing);
    await tester.tap(find.text('Slideshow'));
    expect(opened, ['slideshow 0']);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(heading), place.topLeft);
    final up = find.byTooltip('To the beginning');
    expect(tester.getRect(up).right, greaterThan(390));
    await tester.tap(up);
    await tester.pumpAndSettle();
    expect(controller.scroll.offset, 0);
    expect(up, findsNothing);
    await tester.tap(find.byTooltip('Back'));
    expect(opened.last, 'back');
  });

  testWidgets('GAL-37 a long name is shortened, its number never', (tester) async {
    await open(tester, heading: 'Pets of all my friends and neighbours in the old town');
    expect(tester.getRect(find.text(' (400)')).right, lessThanOrEqualTo(400));
  });

  testWidgets('3.6 on a wide screen the toolbar is at the right, beside the photos', (tester) async {
    await open(tester, size: const Size(800, 380));
    final (toolbar, grid) = (tester.getRect(find.byType(PhotoToolbar)), tester.getRect(find.byType(PhotoGrid)));
    expect((toolbar.top, toolbar.right, toolbar.bottom), (0, 800, 380));
    expect((grid.right, grid.height), (toolbar.left, 380));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    // The phone is turned: the photos stay in view.
    tester.view.physicalSize = const Size(380, 800);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(PhotoToolbar)).bottom, 800);
    expect(tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller?.offset, greaterThan(0));
  });

  testWidgets('3.6, NFR-17 with large text the buttons at the right can be scrolled', (tester) async {
    final controller = await open(tester, size: const Size(800, 300), textScale: 2);
    controller.toggleSelected(0);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(PhotoToolbar), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Select all'), findsOneWidget);
  });

  testWidgets('SEL-7 one button copies or moves, after a question', (tester) async {
    final controller = await open(tester);
    Future<void> choose(String answer) async {
      controller.toggleSelected(1);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy/Move'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
    }

    await choose('Cancel');
    expect(commands.calls, isEmpty);
    expect(controller.isSelecting, isTrue);
    controller.clearSelection();
    await choose('Copy');
    controller.clearSelection();
    await choose('Move');
    expect(commands.calls, ['copy 2', 'move 2']);
    expect(controller.isSelecting, isFalse);
  });

  testWidgets('SEL-1 to SEL-5 a long press selects, more taps add, and the last one ends it', (tester) async {
    final controller = await open(tester);
    Finder photo(int id) => find.byKey(ValueKey(id));
    await tester.longPress(photo(2));
    await tester.pumpAndSettle();
    expect(controller.selectedCount, 1);
    final mark = tester.widget<Icon>(find.descendant(of: photo(2), matching: find.byIcon(Icons.check)));
    expect(mark.size, 33);
    final frames = tester
        .widgetList<DecoratedBox>(find.descendant(of: photo(2), matching: find.byType(DecoratedBox)))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>();
    expect(frames.where((frame) => frame.border?.top.color == selectionColor), hasLength(1));
    await tester.tap(photo(3));
    await tester.pumpAndSettle();
    expect(controller.selectedCount, 2);
    expect(opened, isEmpty);
    // Everything up to the nearest selected photo.
    await tester.longPress(photo(7));
    await tester.pumpAndSettle();
    expect([for (final id in controller.selectedPhotos) id.value], [2, 3, 4, 5, 6, 7]);
    await tester.longPress(photo(5));
    await tester.pumpAndSettle();
    expect(controller.selectedCount, 6);
    expect(opened, ['open 4']);
    tester.view.physicalSize = const Size(800, 400);
    await tester.pumpAndSettle();
    expect(controller.selectedCount, 6);
    for (var i = 2; i <= 7; i++) {
      await tester.tap(photo(i));
      await tester.pumpAndSettle();
    }
    expect(controller.isSelecting, isFalse);
  });

  testWidgets('SEL-7 the toolbar has the commands, SEL-8 a done command ends the selection', (tester) async {
    final controller = await open(tester);
    Future<void> select() async {
      await tester.longPress(find.byKey(const ValueKey(2)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(4)));
      await tester.pumpAndSettle();
    }

    await select();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(commands.calls, ['share 2 4']);
    expect(controller.isSelecting, isFalse);
    await select();
    await tester.tap(find.text('Fav./Tags'));
    await tester.pumpAndSettle();
    expect(controller.isSelecting, isFalse);
    // The user gave up.
    commands.answer = false;
    await select();
    await tester.longPress(find.text('Fav./Tags'));
    await tester.pumpAndSettle();
    expect(commands.calls.last, 'tags 2 4');
    expect(controller.isSelecting, isTrue);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit properties'));
    await tester.pumpAndSettle();
    expect(commands.calls.last, 'properties 2 4');
  });

  testWidgets('PEO-11 the album of a person, and no other, has a command for wrong photos', (tester) async {
    Future<void> openMenu(PhotoSource source) async {
      await open(tester, source: source);
      await tester.longPress(find.byKey(const ValueKey(2)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
    }

    await openMenu(const CameraPhotos());
    expect(find.text('Not this person'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await openMenu(const AlbumPhotos(PersonAlbumId(7)));
    await tester.tap(find.text('Not this person'));
    await tester.pumpAndSettle();
    expect(commands.calls, ['removeFromPerson 7 2']);
  });

  testWidgets('PEO-24 in the album of a person, a single photo can give the main face', (tester) async {
    await open(tester, source: const AlbumPhotos(PersonAlbumId(7)));
    await tester.longPress(find.byKey(const ValueKey(2)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(4)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Not this person'), findsOneWidget);
    expect(find.text('Use as main face'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(4)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use as main face'));
    await tester.pumpAndSettle();
    expect(commands.calls, ['useAsMainFace 7 2']);
  });

  testWidgets('GAL-11 to GAL-14 a tap on the star makes a favourite, a long press opens the tags', (tester) async {
    final handle = tester.ensureSemantics();
    photos.metadata[2] = const PhotoMetadata(tags: [favoriteTag]);
    photos.metadata[3] = const PhotoMetadata(tags: ['Rome']);
    await stars.load();
    await open(tester);
    Finder star(int id, String label) =>
        find.descendant(of: find.byKey(ValueKey(id)), matching: find.bySemanticsLabel(label));
    expect(star(2, 'favourite, on'), findsOneWidget);
    expect(star(3, 'favourite, off, has tags'), findsOneWidget);
    await tester.tap(star(4, 'favourite, off'));
    await tester.longPress(star(4, 'favourite, off'));
    await tester.pumpAndSettle();
    expect(commands.calls, ['favourite 4', 'tags 4']);
    expect(opened, isEmpty);
    handle.dispose();
  });

  testWidgets('SEL-8 copying, moving and deleting end the selection', (tester) async {
    final controller = await open(tester);
    for (final (label, call) in [('Copy', 'copy 2'), ('Move', 'move 2'), ('Delete', 'delete 2')]) {
      await tester.longPress(find.byKey(const ValueKey(2)));
      await tester.pumpAndSettle();
      if (label != 'Delete') {
        await tester.tap(find.text('Copy/Move'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect((commands.calls.last, controller.isSelecting), (call, false));
    }
  });

  testWidgets('VIE-31 a motion photo has a badge of its own and says so', (tester) async {
    photos.motions = {2};
    await open(tester);
    expect(find.byType(MotionBadge), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Photo 2 of .*, motion photo')), findsOneWidget);
  });

  testWidgets('ALB-8 the recycle bin shows the days left and has its own commands only', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    photos.bin.addAll({3: now + 30 * 86400 - 5, 2: now + 100});
    await open(tester, source: const AlbumPhotos(FixedAlbumId(FixedAlbum.recycleBin)));
    expect(find.text('30 days'), findsOneWidget);
    expect(find.text('1 day'), findsOneWidget);
    for (final label in ['Slideshow', 'Search', 'More', 'Share', 'Date taken']) {
      expect(find.text(label), findsNothing, reason: label);
    }
    await tester.tap(find.text('Empty recycle bin'));
    await tester.longPress(find.byKey(const ValueKey(2)));
    await tester.pumpAndSettle();
    expect(find.text('Empty recycle bin'), findsNothing);
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey(3)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for good'));
    expect(commands.calls, ['erase 3 2', 'restore 2', 'erase 3']);
  });
}
