import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/details_panel.dart';
import 'package:simplyphoto/features/viewer/details_style.dart';
import 'package:simplyphoto/features/viewer/histogram_view.dart';
import 'package:simplyphoto/features/viewer/photo_page.dart';
import 'package:simplyphoto/features/viewer/twist_hint.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/video_playback.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/motion_badge.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

import '../../fakes.dart';

void main() {
  late FakePhotos photos;
  late MemorySettings store;
  late AppSettings settings;
  late FakeActions actions;
  late FakeAddresses addresses;
  late FakeCommands commands;
  late PhotoStars stars;
  late FakeVideo video;
  late bool isPlayable;
  final shown = <int>[];
  final clips = <MotionClip?>[];

  setUp(() async {
    // Photos have the same numbers in every test.
    TestWidgetsFlutterBinding.ensureInitialized();
    PaintingBinding.instance.imageCache.clear();
    photos = FakePhotos(5)..videos = {3};
    // Most tests are not about the hint.
    store = MemorySettings()..values['viewer.twisted'] = 'yes';
    settings = await AppSettings.load(store);
    actions = FakeActions();
    addresses = FakeAddresses();
    commands = FakeCommands();
    stars = PhotoStars(photos);
    video = FakeVideo();
    isPlayable = true;
    shown.clear();
    clips.clear();
  });

  Future<VideoPlayback> openVideo(PhotoAddress address, {MotionClip? clip}) async {
    clips.add(clip);
    return isPlayable ? video : throw PlatformException(code: 'VideoError');
  }

  Future<void> open(
    WidgetTester tester, {
    int index = 0,
    bool isSlideshow = false,
    Size size = const Size(400, 800),
    TextDirection direction = TextDirection.ltr,
    Brightness brightness = Brightness.light,
    PhotoSource source = const CameraPhotos(),
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    final list = await photos.photos(source, SortOrder.initial);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => Directionality(textDirection: direction, child: child ?? const SizedBox()),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              Navigator.push(
                context,
                viewerRoute(
                  (context) => ViewerScreen(
                    photos: photos,
                    store: store,
                    settings: settings,
                    stars: stars,
                    commands: commands,
                    actions: actions,
                    openVideo: openVideo,
                    addresses: AddressLookup(
                      photos: photos,
                      service: addresses,
                      settings: settings,
                      places: FakePlaces(),
                    ),
                    source: source,
                    order: SortOrder.initial,
                    list: list,
                    index: index,
                    heroScope: 'gallery',
                    isSlideshow: isSlideshow,
                    onShown: (id) => shown.add(id.value),
                    onSettings: () {},
                    onAbout: () {},
                  ),
                ),
              ),
            ),
            child: const Text('gallery'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('gallery'));
    await tester.pump();
    // Pictures are decoded outside the test's clock.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> drag(WidgetTester tester, Offset by, {int milliseconds = 200}) async {
    await tester.timedDragFrom(const Offset(200, 420), by, Duration(milliseconds: milliseconds));
    await settle(tester);
  }

  /// Moves two fingers around the centre, from one distance and angle to another.
  Future<void> twoFingers(WidgetTester tester, {double from = 200, double to = 200, double degrees = 0}) async {
    const centre = Offset(200, 400);
    Offset at(double distance, double angle) => Offset.fromDirection(angle * math.pi / 180, distance / 2);
    final one = await tester.startGesture(centre + at(from, 0), pointer: 7);
    final two = await tester.startGesture(centre - at(from, 0), pointer: 8);
    for (var i = 1; i <= 20; i++) {
      final place = at(from + (to - from) * i / 20, degrees * i / 20);
      await one.moveTo(centre + place);
      await two.moveTo(centre - place);
      await tester.pump(const Duration(milliseconds: 10));
    }
    await one.up();
    await two.up();
    await settle(tester);
  }

  PhotoView view(WidgetTester tester) =>
      tester.widgetList<PhotoPage>(find.byType(PhotoPage)).singleWhere((page) => page.isCurrent).view.value;

  bool isToolbarShown(WidgetTester tester) =>
      tester
          .widget<AnimatedOpacity>(find.ancestor(of: find.text('Share'), matching: find.byType(AnimatedOpacity)))
          .opacity ==
      1;

  final isOpen = find.byType(ViewerScreen);

  /// A cell of the details, without the invisible signs that break its lines.
  Finder detail(String text) => find.byWidgetPredicate(
    (widget) => widget is Text && widget.textSpan?.toPlainText().replaceAll('\u200B', '') == text,
  );

  testWidgets('PEO-24 the album of a person, and no other, can use the photo as main face', (tester) async {
    Future<void> openMenu(PhotoSource source) async {
      await open(tester, source: source, size: const Size(400, 1200));
      await tester.tap(find.text('More'));
      await settle(tester);
    }

    await openMenu(const CameraPhotos());
    expect(find.text('Set as …'), findsOneWidget);
    expect(find.text('Use as main face'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await openMenu(const AlbumPhotos(PersonAlbumId(7)));
    await tester.tap(find.text('Use as main face'));
    await settle(tester);
    expect(commands.calls, ['useAsMainFace 7 ${shown.last}']);
  });

  testWidgets('VIE-6 swiping turns the page, but not beyond the ends', (tester) async {
    await open(tester);
    await drag(tester, const Offset(-90, 10));
    expect(shown, [1, 2]);
    await drag(tester, const Offset(100, 0), milliseconds: 900);
    await drag(tester, const Offset(100, 0));
    expect(shown, [1, 2, 1]);
    await drag(tester, const Offset(-50, 0), milliseconds: 900);
    expect(shown, [1, 2, 1]);
  });

  testWidgets('NFR-16 in right-to-left languages the pages turn the other way', (tester) async {
    await open(tester, direction: TextDirection.rtl);
    await drag(tester, const Offset(90, 0));
    expect(shown, [1, 2]);
  });

  for (final direction in TextDirection.values) {
    testWidgets('NFR-16 in landscape the toolbar is opposite the arrow and the details, $direction', (tester) async {
      await open(tester, direction: direction, size: const Size(800, 400));
      final isLtr = direction == TextDirection.ltr;
      final toolbar = tester.getRect(find.byType(PhotoToolbar));
      final back = tester.getRect(find.byKey(const ValueKey('viewer-back')));
      expect(isLtr ? toolbar.right : toolbar.left, isLtr ? 800 : 0);
      expect(back.overlaps(toolbar), isFalse);
      await tester.timedDragFrom(const Offset(400, 150), const Offset(0, 100), const Duration(milliseconds: 200));
      await settle(tester);
      final details = tester.getRect(find.byType(DetailsPanel));
      expect(isLtr ? details.left : details.right, isLtr ? 0 : 800);
    });
  }

  testWidgets('9.2 swiping down opens the details, up closes them, up again closes the viewer', (tester) async {
    await open(tester);
    await drag(tester, const Offset(0, 100));
    expect(detail('DCIM/Camera/1.jpg'), findsOneWidget);
    await tester.timedDragFrom(const Offset(200, 700), const Offset(0, -100), const Duration(milliseconds: 200));
    await settle(tester);
    expect(find.byType(DetailsPanel), findsNothing);
    expect(isOpen, findsOneWidget);
    await drag(tester, const Offset(0, -100));
    expect(isOpen, findsNothing);
  });

  testWidgets('VIE-30 a floating arrow comes and goes with the toolbar and leads back to the gallery', (tester) async {
    await open(tester);
    final back = find.byKey(const ValueKey('viewer-back'));
    expect(tester.getTopLeft(back), const Offset(4, 4));
    expect(back.hitTestable(), findsOneWidget);
    await tester.tapAt(const Offset(200, 400));
    await settle(tester);
    expect(isToolbarShown(tester), isFalse);
    expect(back.hitTestable(), findsNothing);
    await tester.tapAt(const Offset(200, 400));
    await settle(tester);
    await tester.tap(back);
    await settle(tester);
    expect(isOpen, findsNothing);
  });

  testWidgets('DET-13 the small arrow before the path closes the details only', (tester) async {
    await open(tester);
    await drag(tester, const Offset(0, 100));
    final back = find.byKey(const ValueKey('viewer-back'));
    expect(back.hitTestable(), findsNothing);
    final arrow = find.byTooltip('Close details');
    final (place, path) = (tester.getRect(arrow), tester.getRect(detail('DCIM/Camera/1.jpg')));
    expect(path.left, inInclusiveRange(place.right, place.right + 8));
    expect(path.center.dy, closeTo(place.center.dy, 1));
    await tester.tap(arrow);
    await settle(tester);
    expect(find.byType(DetailsPanel), findsNothing);
    expect(isOpen, findsOneWidget);
    expect(back.hitTestable(), findsOneWidget);
  });

  testWidgets('DET-13, VIE-30 the floating arrow appears then, also when the toolbar had hidden itself', (
    tester,
  ) async {
    await open(tester);
    await drag(tester, const Offset(0, 100));
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    await tester.tap(find.byTooltip('Close details'));
    await settle(tester);
    expect(find.byKey(const ValueKey('viewer-back')).hitTestable(), findsOneWidget);
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.text('Delete').hitTestable(), findsNothing);
  });

  testWidgets('NFR-18 a screen reader finds the small arrow at its own place', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await drag(tester, const Offset(0, 100));
    final node = tester.getSemantics(find.byTooltip('Close details'));
    expect(node.rect.size, tester.getSize(find.byTooltip('Close details')));
    semantics.dispose();
  });

  testWidgets('NAV-2 Back closes the details first, DET-2 they are open again next time', (tester) async {
    await open(tester);
    await drag(tester, const Offset(0, 100));
    expect(store.values['viewer.details'], 'yes');
    await drag(tester, const Offset(-120, 0));
    expect(detail('DCIM/Camera/2.jpg'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(DetailsPanel), findsNothing);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(isOpen, findsNothing);
    store.values['viewer.details'] = 'yes';
    await open(tester);
    expect(find.byType(DetailsPanel), findsOneWidget);
  });

  testWidgets('9.2 pinch and double tap zoom, and a drag then moves the photo instead of the page', (tester) async {
    await open(tester);
    await twoFingers(tester, from: 100, to: 250);
    expect(view(tester).zoom, closeTo(2.3, 0.3));
    final before = view(tester).x;
    await drag(tester, const Offset(-90, 0), milliseconds: 600);
    expect(view(tester).x, lessThan(before));
    expect(shown, [1]);
    await tester.tapAt(const Offset(200, 420));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(const Offset(200, 420));
    await settle(tester);
    expect(view(tester).zoom, 1);
    await twoFingers(tester, from: 250, to: 100);
    expect(view(tester).zoom, 1);
    expect(isOpen, findsOneWidget);
  });

  testWidgets('VIE-8 twisting turns the view by quarters, VIE-9 not kept', (tester) async {
    await open(tester);
    await twoFingers(tester, degrees: 80);
    expect(view(tester).angle, closeTo(math.pi / 2, 1e-9));
    await twoFingers(tester, degrees: 30);
    expect(view(tester).angle, closeTo(math.pi / 2, 1e-9));
    await drag(tester, const Offset(-120, 0));
    await drag(tester, const Offset(120, 0));
    expect(shown, [1, 2, 1]);
    expect(view(tester).angle, 0);
  });

  testWidgets('NFR-19 the menu turns a photo too, but not a video', (tester) async {
    await open(tester);
    await tester.tap(find.text('More'));
    await settle(tester);
    await tester.tap(find.text('Turn'));
    await settle(tester);
    expect(view(tester).angle, closeTo(math.pi / 2, 1e-9));
    await drag(tester, const Offset(-120, 0));
    await drag(tester, const Offset(-120, 0));
    await tester.tap(find.text('More'));
    await settle(tester);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Turn')).enabled, isFalse);
  });

  testWidgets('VIE-10 a hint teaches twisting once per photo, and never after the first twist', (tester) async {
    store.values.remove('viewer.twisted');
    await open(tester);
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byType(TwistHint), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.byType(TwistHint), findsNothing);
    await drag(tester, const Offset(-120, 0));
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byType(TwistHint), findsOneWidget);
    await drag(tester, const Offset(120, 0));
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byType(TwistHint), findsNothing);
    await twoFingers(tester, degrees: 60);
    expect(store.values['viewer.twisted'], 'yes');
    await drag(tester, const Offset(-120, 0));
    await drag(tester, const Offset(-120, 0));
    await drag(tester, const Offset(-120, 0));
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byType(TwistHint), findsNothing);
  });

  testWidgets('VIE-11 the toolbar hides after 3 s, three times later with the menu, and a tap brings it back', (
    tester,
  ) async {
    await open(tester);
    expect(isToolbarShown(tester), isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(isToolbarShown(tester), isFalse);
    await tester.tapAt(const Offset(200, 420));
    await settle(tester);
    expect(isToolbarShown(tester), isTrue);
    await tester.tap(find.text('More'));
    await tester.pump(const Duration(seconds: 8));
    expect(isToolbarShown(tester), isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(isToolbarShown(tester), isFalse);
  });

  testWidgets('VIE-11 the toolbar stays while a command asks something, and hides 3 s later', (tester) async {
    await open(tester);
    final answered = Completer<void>();
    commands.question = () => answered.future;
    await tester.tap(find.text('Delete'));
    await tester.pump(const Duration(seconds: 10));
    expect(isToolbarShown(tester), isTrue);
    answered.complete();
    await tester.pump(const Duration(seconds: 2));
    expect(isToolbarShown(tester), isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(isToolbarShown(tester), isFalse);
  });

  testWidgets('VIE-11 the toolbar never hides if the user wants that', (tester) async {
    await settings.setToolbarDelay(null);
    await open(tester);
    await tester.pump(const Duration(minutes: 1));
    expect(isToolbarShown(tester), isTrue);
  });

  testWidgets('9.3 the toolbar lies at the right edge in landscape', (tester) async {
    await open(tester, size: const Size(800, 400));
    expect(tester.getCenter(find.text('Share')).dx, greaterThan(680));
    expect(tester.getCenter(find.text('Edit')).dy, greaterThan(tester.getCenter(find.text('Share')).dy));
  });

  testWidgets('VIE-16 when the photo is gone the next one comes, and without any the viewer closes', (tester) async {
    await open(tester, index: 4);
    photos.ids = [1, 2, 4];
    photos.changed.add(null);
    await settle(tester);
    expect(shown, [5, 4]);
    photos.ids = [];
    photos.changed.add(null);
    await settle(tester);
    expect(isOpen, findsNothing);
  });

  testWidgets('VIE-18, VIE-19 the slideshow goes on by itself, starts again after the last photo', (tester) async {
    photos.videos = {};
    await open(tester, index: 3);
    await tester.tap(find.text('More'));
    await settle(tester);
    await tester.tap(find.text('Slideshow'));
    await settle(tester);
    expect(shown, [4, 5]);
    expect(isToolbarShown(tester), isFalse);
    expect(actions.calls, ['screen on true']);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(shown, [4, 5, 1, 2]);
    // VIE-21: any touch stops it, and does nothing else.
    await tester.tapAt(const Offset(200, 420));
    await tester.pump(const Duration(seconds: 5));
    expect(shown, [4, 5, 1, 2]);
    expect(isToolbarShown(tester), isFalse);
    expect(actions.calls.last, 'screen on false');
  });

  testWidgets('VIE-20 a slideshow plays videos to their end and skips broken ones', (tester) async {
    await open(tester, index: 1, isSlideshow: true);
    expect(shown, [2]);
    await tester.pump(const Duration(milliseconds: 1500));
    await settle(tester);
    expect(video.calls, ['play']);
    await tester.pump(const Duration(seconds: 20));
    expect(shown, [2, 3]);
    video.end();
    await settle(tester);
    expect(shown, [2, 3, 4]);
    isPlayable = false;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 1500));
      await settle(tester);
    }
    expect(shown.take(9), [2, 3, 4, 5, 1, 2, 3, 4, 5]);
    expect(find.byType(SnackBar), findsNothing);
  });

  group('9.7 motion photos', () {
    final moving = find.byKey(const ValueKey('moving picture'));
    const middle = Offset(200, 420);

    setUp(
      () => photos
        ..videos = {3}
        ..motions = {1, 2},
    );

    double badge(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: find.byType(MotionBadge), matching: find.byType(AnimatedOpacity)).first,
        )
        .opacity;

    testWidgets('VIE-31 the badge comes and goes with the toolbar, and only on a motion photo', (tester) async {
      await open(tester, index: 1);
      expect(badge(tester), 1);
      await tester.tapAt(middle);
      await settle(tester);
      expect(badge(tester), 0);
      await tester.tapAt(middle);
      await settle(tester);
      await drag(tester, const Offset(-250, 0));
      expect(shown, [2, 3]);
      expect(badge(tester), 0);
    });

    testWidgets('VIE-32 holding plays the clip again and again, letting go shows the photo', (tester) async {
      await open(tester);
      final finger = await tester.startGesture(middle);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(moving, findsOneWidget);
      expect(clips, [photos.clip]);
      expect(video.calls, ['play']);
      video.end();
      await tester.pump();
      expect(video.calls, ['play', 'play']);
      expect(moving, findsOneWidget);
      await finger.up();
      await settle(tester);
      expect(moving, findsNothing);
      expect(video.calls.last, 'close');
      expect(isToolbarShown(tester), isTrue, reason: 'it was no tap');
    });

    testWidgets('VIE-32 it plays while zoomed, and a second finger ends it', (tester) async {
      await open(tester);
      await twoFingers(tester, from: 100, to: 250);
      await settle(tester);
      final finger = await tester.startGesture(middle);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(moving, findsOneWidget);
      final second = await tester.startGesture(const Offset(100, 300), pointer: 9);
      await tester.pump();
      expect(moving, findsNothing);
      await second.up();
      await finger.up();
      await settle(tester);
    });

    testWidgets('VIE-32 a finger that moves first is a swipe, and one that leaves early plays nothing', (tester) async {
      await open(tester);
      await drag(tester, const Offset(-250, 0));
      expect(shown, [1, 2]);
      expect(clips, isEmpty);
      final opening = Completer<MotionClip?>();
      photos.finding = opening.future;
      final finger = await tester.startGesture(middle);
      await tester.pump(const Duration(milliseconds: 600));
      await finger.up();
      opening.complete(photos.clip);
      await settle(tester);
      expect(clips, isEmpty);
      expect(moving, findsNothing);
    });

    testWidgets('VIE-33 "Play motion" plays the clip once, and is there only for a motion photo', (tester) async {
      await open(tester, index: 1);
      await tester.tap(find.text('More'));
      await settle(tester);
      await tester.tap(find.text('Play motion'));
      await settle(tester);
      expect(moving, findsOneWidget);
      video.end();
      await settle(tester);
      expect(moving, findsNothing);
      expect(video.calls, ['play', 'close']);
      await drag(tester, const Offset(-250, 0));
      await tester.tap(find.text('More'));
      await settle(tester);
      expect(find.text('Play motion'), findsNothing);
    });

    testWidgets('VIE-34 it stands still in a slideshow, where a touch only stops the slideshow', (tester) async {
      await open(tester, isSlideshow: true);
      final finger = await tester.startGesture(middle);
      await tester.pump(const Duration(milliseconds: 700));
      await finger.up();
      await settle(tester);
      expect(clips, isEmpty);
    });

    testWidgets('VIE-35 a clip that cannot be played is told, and the photo stays', (tester) async {
      isPlayable = false;
      await open(tester);
      final finger = await tester.startGesture(middle);
      await tester.pump(const Duration(milliseconds: 600));
      await finger.up();
      await settle(tester);
      expect(find.text('This clip cannot be played.'), findsOneWidget);
      expect(moving, findsNothing);
      expect(shown, [1]);
    });
  });

  group('VIE-36 pan and zoom', () {
    const interval = Duration(milliseconds: 1500);
    const atRest = Rect.fromLTWH(0, 200, 400, 400);

    setUp(() async {
      photos.videos = {};
      await settings.setPansAndZooms(value: true);
    });

    /// Where photo number [id] is on the screen.
    Rect place(WidgetTester tester, int id) => tester.getRect(
      find.descendant(of: find.byKey(ValueKey(PhotoId(id))), matching: find.byType(PhotoLayers)).first,
    );

    Matcher near(Rect rect) => rectMoreOrLessEquals(rect, epsilon: 0.01);

    testWidgets('a photo grows evenly from its place of rest, the next one shrinks to it', (tester) async {
      await open(tester, isSlideshow: true);
      final first = place(tester, 1);
      await tester.pump(const Duration(milliseconds: 300));
      final second = place(tester, 1);
      await tester.pump(const Duration(milliseconds: 300));
      final third = place(tester, 1);
      expect(second.width, greaterThan(first.width));
      expect(third.width - second.width, closeTo(second.width - first.width, 0.01));
      expect(second.center, isNot(first.center));
      expect(third.expandToInclude(atRest), near(third));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(shown, [1, 2]);
      await tester.pump(const Duration(milliseconds: 300));
      final large = place(tester, 2);
      expect(large.width, greaterThan(400));
      await tester.pump(const Duration(milliseconds: 600));
      expect(place(tester, 2).width, inExclusiveRange(400, large.width));
      await tester.tapAt(const Offset(200, 420));
      await settle(tester);
    });

    testWidgets('a photo that leaves the screen does not jump', (tester) async {
      await open(tester, isSlideshow: true);
      var before = atRest;
      while (shown.length < 2) {
        before = place(tester, 1);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(before.width, greaterThan(415));
      expect(place(tester, 1).width, closeTo(before.width, 0.5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(place(tester, 1).width, 400);
      await tester.tapAt(const Offset(200, 420));
      await settle(tester);
    });

    testWidgets('a touch brings the photo back to rest without a jump', (tester) async {
      await open(tester, isSlideshow: true);
      await tester.pump(const Duration(milliseconds: 700));
      final before = place(tester, 1);
      await tester.tapAt(const Offset(200, 420));
      await tester.pump();
      expect(place(tester, 1), near(before));
      await tester.pump(const Duration(milliseconds: 60));
      expect(place(tester, 1).width, inExclusiveRange(400, before.width));
      await settle(tester);
      expect(place(tester, 1), near(atRest));
      await tester.pump(interval * 2);
      expect(place(tester, 1), near(atRest));
    });

    testWidgets('photos stay still without a slideshow and if it is off', (tester) async {
      await open(tester);
      await tester.pump(interval);
      expect(place(tester, 1), near(atRest));
      await tester.pageBack();
      await settle(tester);
      await settings.setPansAndZooms(value: false);
      await open(tester, isSlideshow: true);
      await tester.pump(const Duration(milliseconds: 700));
      expect(place(tester, 1), near(atRest));
      await tester.tapAt(const Offset(200, 420));
      await settle(tester);
    });

    testWidgets('LOK-3 photos stay still if the phone is set to less movement', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(tester, isSlideshow: true);
      await tester.pump(const Duration(milliseconds: 700));
      expect(place(tester, 1), near(atRest));
      await tester.tapAt(const Offset(200, 420));
      await settle(tester);
    });

    testWidgets('animated GIFs and videos stay still', (tester) async {
      photos
        ..animated = {1}
        ..videos = {2};
      await open(tester, isSlideshow: true);
      await tester.pump(const Duration(milliseconds: 700));
      expect(place(tester, 1), near(atRest));
      await tester.pump(const Duration(milliseconds: 800));
      await settle(tester);
      expect(shown, [1, 2]);
      expect(place(tester, 2), near(atRest));
      await tester.tapAt(const Offset(200, 420));
      await settle(tester);
    });
  });

  testWidgets('VID-1 to VID-3 a video plays on tap, pauses with controls, and stops', (tester) async {
    await open(tester, index: 2);
    expect(video.calls, isEmpty);
    await tester.tap(find.byTooltip('Play'));
    await settle(tester);
    expect(find.byKey(const ValueKey('moving picture')), findsOneWidget);
    expect(find.byTooltip('Close video'), findsNothing);
    expect(isToolbarShown(tester), isFalse);
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    expect(video.calls, ['play', 'pause']);
    expect(find.text('1:05'), findsOneWidget);
    await tester.tap(find.byTooltip('10 seconds forward'));
    await tester.pump();
    expect(find.text('0:10'), findsOneWidget);
    await tester.tap(find.byTooltip('10 seconds back'));
    await tester.tap(find.byTooltip('10 seconds back'));
    await tester.pump();
    expect(video.position, Duration.zero);
    // VID-4: the position bar never turns the page.
    await tester.timedDrag(find.byType(Slider), const Offset(120, 0), const Duration(milliseconds: 200));
    await settle(tester);
    expect(shown, [3]);
    expect(video.position, greaterThan(const Duration(seconds: 20)));
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    expect(video.calls, ['play', 'pause', 'play']);
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    expect(find.byTooltip('Stop'), findsNothing);
    await tester.tap(find.byTooltip('Close video'));
    await settle(tester);
    expect(video.calls.last, 'close');
    expect(find.byType(ViewerScreen), findsNothing);
  });

  testWidgets('VID-5 turning the page or leaving the app stops playing', (tester) async {
    await open(tester, index: 2);
    await tester.tap(find.byTooltip('Play'));
    await settle(tester);
    await drag(tester, const Offset(-120, 0));
    expect(shown, [3, 4]);
    expect(video.calls, ['play', 'close']);
    await drag(tester, const Offset(120, 0));
    await tester.tap(find.byTooltip('Play'));
    await settle(tester);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(video.calls, ['play', 'close', 'play', 'close']);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  });

  Future<void> play(WidgetTester tester, {String button = 'Play'}) async {
    await tester.tap(find.byTooltip(button));
    await settle(tester);
  }

  testWidgets('VID-9 the speed is chosen while paused, and holds for the next video but not in a slideshow', (
    tester,
  ) async {
    await open(tester, index: 2);
    await play(tester);
    expect(video.speeds, isEmpty);
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    await tester.tap(find.text('1x'));
    await tester.pump();
    await tester.tap(find.text('1.5x'));
    await tester.pump();
    expect(find.text('2x'), findsOneWidget);
    expect(video.speeds, [1.5, 2]);
    await drag(tester, const Offset(-120, 0));
    await drag(tester, const Offset(120, 0));
    await play(tester);
    expect(video.speeds, [1.5, 2, 2]);
    await drag(tester, const Offset(120, 0));
    video.speeds.clear();
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    await tester.tap(find.text('More'));
    await settle(tester);
    await tester.tap(find.text('Slideshow'));
    await settle(tester);
    expect([shown.last, video.calls.last, video.speeds], [3, 'play', isEmpty]);
  });

  testWidgets('VID-10 a held video plays faster until the finger is lifted, and is not paused', (tester) async {
    await open(tester, index: 2);
    await play(tester);
    final finger = await tester.startGesture(const Offset(200, 300));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(
      [video.speeds, find.text('2x').evaluate().length],
      [
        [2.0],
        1,
      ],
    );
    // A finger that rests is not quite still, which is neither a swipe nor a volume.
    await finger.moveBy(const Offset(0, -100));
    await finger.up();
    await settle(tester);
    expect(
      [video.speeds, find.text('2x').evaluate().length],
      [
        [2.0, 1.0],
        0,
      ],
    );
    expect(
      [video.calls, actions.loudness],
      [
        ['play'],
        0.5,
      ],
    );
    // Paused, nothing is to be sped up.
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    await tester.longPressAt(const Offset(200, 300));
    await settle(tester);
    expect(video.speeds, [2, 1]);
  });

  testWidgets('VID-11 a swipe on a playing video changes the volume, on a paused one it opens the details', (
    tester,
  ) async {
    await open(tester, index: 2);
    await play(tester);
    await drag(tester, const Offset(0, -120));
    expect(actions.loudness, inInclusiveRange(0.65, 0.8));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await drag(tester, const Offset(0, 700));
    expect(actions.loudness, 0);
    expect(find.byIcon(Icons.volume_off), findsOneWidget);
    expect(
      [isOpen.evaluate().length, find.byType(DetailsPanel).evaluate().length, video.calls],
      [
        1,
        0,
        ['play'],
      ],
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    await tester.timedDragFrom(const Offset(200, 200), const Offset(0, 120), const Duration(milliseconds: 200));
    await settle(tester);
    expect((find.byType(DetailsPanel).evaluate().length, actions.loudness), (1, 0));
  });

  testWidgets('VID-11 the volume sign vanishes also if the phone answers after the swipe', (tester) async {
    await open(tester, index: 2);
    await play(tester);
    final answer = actions.volumeAnswer = Completer();
    await drag(tester, const Offset(0, -120));
    expect((find.byType(LinearProgressIndicator).evaluate().length, actions.loudness), (0, 0.5));
    answer.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(actions.loudness, greaterThan(0.6));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('VID-13 a video goes on where it was stopped, and its page says where', (tester) async {
    photos.stopped[3] = const Duration(seconds: 21);
    await open(tester, index: 2);
    expect(find.text('0:21'), findsOneWidget);
    await play(tester, button: 'Resume');
    expect(
      [video.position, video.calls],
      [
        const Duration(seconds: 21),
        ['play'],
      ],
    );
    video.position = const Duration(seconds: 40);
    await drag(tester, const Offset(-120, 0));
    expect(photos.stopped[3], const Duration(seconds: 40));
    await drag(tester, const Offset(120, 0));
    expect(find.text('0:40'), findsOneWidget);
    await play(tester, button: 'Resume');
    video.end();
    await settle(tester);
    expect([photos.stopped[3], find.byTooltip('Play').evaluate().length], [null, 1]);
  });

  testWidgets('VID-13 neither a slideshow nor a failure changes the place', (tester) async {
    photos.stopped[3] = const Duration(seconds: 21);
    await open(tester, index: 2, isSlideshow: true);
    await settle(tester);
    expect(
      [video.position, video.calls],
      [
        Duration.zero,
        ['play'],
      ],
    );
    video.position = const Duration(seconds: 50);
    video.end();
    await settle(tester);
    expect(photos.stopped[3], const Duration(seconds: 21));
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    await drag(tester, const Offset(120, 0));
    video.isEnded = false;
    await play(tester, button: 'Resume');
    video
      ..position = const Duration(seconds: 30)
      ..fail();
    await settle(tester);
    expect(photos.stopped[3], const Duration(seconds: 21));
  });

  testWidgets('VID-6 a video that cannot be played gives a message, and the still picture stays', (tester) async {
    isPlayable = false;
    await open(tester, index: 2);
    await tester.tap(find.byTooltip('Play'));
    await settle(tester);
    expect(find.text('This video cannot be played.'), findsOneWidget);
    expect(find.byTooltip('Play'), findsOneWidget);
  });

  testWidgets('VID-8 a video without a still picture is seen while it plays', (tester) async {
    photos.unreadable = {3};
    await open(tester, index: 2);
    await tester.tap(find.byTooltip('Play'));
    await settle(tester);
    final picture = find.byKey(const ValueKey('moving picture'));
    // Square, as the video says, and as wide as the screen.
    expect(tester.getSize(picture), Size.square(tester.getSize(find.byType(ViewerScreen)).width));
  });

  testWidgets('VIE-14 edits and shares the photo shown, and says if there is no editor', (tester) async {
    await open(tester, index: 1);
    await tester.tap(find.text('Share'));
    await tester.pump();
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(commands.calls, ['share 2']);
    expect(actions.calls, ['edit test://2']);
    expect(find.byType(SnackBar), findsNothing);
    actions.hasEditor = false;
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(find.text('No app that can edit this is installed.'), findsOneWidget);
  });

  testWidgets('VIE-26 the wallpaper gets the part in the shape of the screen', (tester) async {
    await open(tester);
    await tester.tap(find.text('More'));
    await settle(tester);
    await tester.tap(find.text('Set as …'));
    await settle(tester);
    await tester.tap(find.text('Wallpaper'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Lock screen'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(actions.calls, ['wallpaper 400 home false lock true']);
    // The photo is square and the screen twice as high as wide, so the middle half of its width is seen.
    final part = actions.wallpaper ?? (throw StateError('no part'));
    expect([part.left, part.top, part.right, part.bottom].map((v) => v.toStringAsFixed(3)), [
      '0.250',
      '0.000',
      '0.750',
      '1.000',
    ]);
    expect(find.text('The wallpaper is set.'), findsOneWidget);
  });

  testWidgets('VIE-28 the screen saver is explained before the system page opens', (tester) async {
    await open(tester);
    await tester.tap(find.text('More'));
    await settle(tester);
    await tester.tap(find.text('Set as …'));
    await settle(tester);
    await tester.tap(find.text('Screen saver'));
    await settle(tester);
    expect(actions.calls, isEmpty);
    await tester.tap(find.text('Open settings'));
    await settle(tester);
    expect(actions.calls, ['screen saver test://1']);
  });

  testWidgets('DET-5 a long press copies a value, DET-9 the histogram has a box for each curve', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(tester);
    await drag(tester, const Offset(0, 100));
    await tester.longPress(detail('DCIM/Camera/1.jpg'));
    await settle(tester);
    expect(copied, 'DCIM/Camera/1.jpg');
    expect(find.text('Copied'), findsOneWidget);
    expect(find.byType(HistogramView), findsOneWidget);
    await tester.tap(find.text('Green'));
    await settle(tester);
    expect(store.values['viewer.histogram.hidden'], 'green');
  });

  testWidgets('DET-11 the details are a table with fixed rows, and long values break after a sign', (tester) async {
    photos.metadata[1] = PhotoMetadata(
      taken: DateTime(2017, 4, 19, 17, 1, 16),
      latitude: 35.5,
      longitude: 138.75,
      tags: const [favoriteTag, 'Places', 'a tag so long that it cannot stand beside the star'],
    );
    await open(tester, size: const Size(360, 800));
    await drag(tester, const Offset(0, 100));
    final favourite = tester.getRect(detail('Favourite yes'));
    final tags = tester.getRect(detail('Tags Places, a tag so long that it cannot stand beside the star'));
    final file = tester.getRect(detail('DCIM/Camera/1.jpg'));
    // The tags have a row of their own.
    expect(tags.top, greaterThan(favourite.bottom));
    expect((tags.left, tags.width), (12, 336));
    // In the first row there is the arrow, too.
    expect(file.left, tags.left + 48);
    expect(tags.height, greaterThan(favourite.height));
    final taken = tester.getRect(detail('Taken 2017-04-19 17:01:16'));
    final place = tester.getRect(detail('35.500000, 138.750000'));
    expect([
      file.top,
      taken.top,
      place.top,
      tags.top,
    ], orderedEquals([file.top, taken.top, place.top, tags.top]..sort()));
  });

  testWidgets('DET-11 the values of the camera and the place have fixed columns, in small rows', (tester) async {
    // No address comes to stand before the town.
    await settings.setLooksUpAddresses(value: false);
    photos.metadata[1] = const PhotoMetadata(latitude: 35.5, longitude: 138.75);
    photos.cameras[1] = const CameraData(
      camera: 'HUAWEI VOG-L09',
      exposureMode: ExposureMode.auto,
      iso: 50,
      compensation: -0.8,
      aperture: 1.6,
      shutter: 1 / 4386,
      focalLength: 5.6,
      focalLength35mm: 27,
      flashFired: false,
      isWhiteBalanceAuto: true,
      metering: MeteringMode.pattern,
    );
    await open(tester, size: const Size(400, 800));
    await drag(tester, const Offset(0, 100));
    Rect cell(String text) => tester.getRect(find.ancestor(of: detail(text), matching: find.byType(InkWell)).first);
    final (mode, balance, flash) = (
      cell('Exposure mode Automatic'),
      cell('White balance Automatic'),
      cell('Flash Not fired'),
    );
    expect(flash.top, lessThan(mode.top));
    expect(mode.top, lessThan(balance.top));
    for (final (row, values) in [
      (flash, [('5.6 mm (27 mm)', 2)]),
      (mode, [('−0.8 EV', 1), ('1/4386 s', 1)]),
      (balance, [('ISO 50', 1), ('f/1.6', 1)]),
    ]) {
      var left = row.right;
      for (final (value, columns) in values) {
        final next = cell(value);
        expect(next.top, row.top);
        expect(next.left, closeTo(left, 1));
        expect(next.width, closeTo(97 * columns, 1));
        left = next.right;
      }
    }
    expect(cell('Favourite no').height, lessThan(18));
    final (position, place) = (cell('35.500000, 138.750000'), cell('Siena, Tuscany, Italy'));
    expect(position.top, place.top);
    expect(position.width, closeTo(97, 1));
    expect(place.width, closeTo(97 * 3, 1));
    expect(tester.widget<Text>(detail('5.6 mm (27 mm)')).textSpan?.style?.fontSize, 10);
  });

  testWidgets('9.3 the toolbar shows the map, greyed out until it works', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    double left(String label) => tester.getRect(find.text(label)).left;
    final places = [
      for (final label in ['Share', 'Fav./Tags', 'Map', 'Edit', 'Delete', 'More']) left(label),
    ];
    expect(places, orderedEquals([...places]..sort()));
    expect(tester.getSemantics(find.bySemanticsLabel('Show in map')).flagsCollection.isEnabled, Tristate.isFalse);
    expect(tester.getSemantics(find.bySemanticsLabel('Delete')).flagsCollection.isEnabled, Tristate.isTrue);
    handle.dispose();
  });

  testWidgets('DET-11 favourite stands in the row of metering, or after the values of a video', (tester) async {
    final texts = lookupAppLocalizations(const Locale('en'));
    List<String> rowOfFavourite(PhotoDetails details) => [
      for (final row in detailRows(details, texts, showsPlace: true))
        if (row.cells.any((cell) => cell.name == texts.detailFavourite)) ...[for (final cell in row.cells) cell.value],
    ];
    expect(
      rowOfFavourite(
        const PhotoDetails(
          folder: 'DCIM',
          name: '1.jpg',
          camera: CameraData(iso: 100, metering: MeteringMode.spot),
          tags: ['Rome'],
        ),
      ),
      [texts.meteringSpot, 'no'],
    );
    expect(
      rowOfFavourite(
        const PhotoDetails(
          folder: 'DCIM',
          name: '1.mp4',
          video: VideoData(container: 'MP4'),
        ),
      ),
      ['MP4', 'no'],
    );
  });

  testWidgets('DET-4 the rows hold only known values', (tester) async {
    final texts = lookupAppLocalizations(const Locale('en'));
    List<List<String>> rows(PhotoDetails details) => [
      for (final row in detailRows(details, texts, showsPlace: true)) [for (final cell in row.cells) cell.value],
    ];
    expect(rows(const PhotoDetails(folder: 'DCIM', name: '1.jpg')), [
      ['DCIM/1.jpg'],
      ['no'],
    ]);
    expect(
      rows(
        PhotoDetails(
          folder: 'DCIM',
          name: '1.jpg',
          size: 1024,
          width: 4,
          height: 3,
          taken: DateTime(2020),
          modified: DateTime(2021),
          latitude: 1,
          longitude: 2,
          tags: const [favoriteTag, 'Rome'],
          labels: const ['Dog', 'Animal'],
        ),
      ),
      [
        ['DCIM/1.jpg'],
        ['1 KB', '4 × 3'],
        ['2020-01-01 00:00:00', '2021-01-01 00:00:00'],
        ['yes'],
        ['1.000000, 2.000000'],
        ['Rome'],
        ['Dog, Animal'],
      ],
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('DET-12 the table has one ground and the text contrasts with it, ${brightness.name}', (tester) async {
      await open(tester, brightness: brightness);
      await drag(tester, const Offset(0, 100));
      final cell = detail('Favourite no');
      final colors = Theme.of(tester.element(cell)).colorScheme;
      final ground = tester.widget<ColoredBox>(find.byKey(const ValueKey('details-ground')));
      expect(ground.color, colors.surface.withValues(alpha: detailsOpacity));
      final style = tester.widget<Text>(cell).textSpan?.style;
      expect(style?.color, colors.onSurface);
      expect(style?.shadows?.every((shadow) => shadow.color == colors.surface), isTrue);
    });
    testWidgets('LOK-1 the ground of the viewer and its toolbar have the same theme, ${brightness.name}', (
      tester,
    ) async {
      await open(tester, brightness: brightness);
      final colors = Theme.of(tester.element(find.text('Share'))).colorScheme;
      final ground = tester.widget<ColoredBox>(find.byKey(const ValueKey('viewer-ground')));
      expect(ground.color, colors.surface);
      final bars = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byWidgetPredicate((widget) => widget is AnnotatedRegion<SystemUiOverlayStyle>).last,
      );
      expect(bars.value.statusBarIconBrightness, isNot(brightness));
    });

    testWidgets('DET-9 small boxes lie on the histogram, whose ground is 80 % transparent, ${brightness.name}', (
      tester,
    ) async {
      // The font of the tests is wide.
      await open(tester, brightness: brightness, size: const Size(600, 900));
      await drag(tester, const Offset(0, 100));
      final histogram = tester.getRect(find.byType(HistogramView));
      expect(find.byType(Checkbox), findsNWidgets(4));
      for (final name in ['Red', 'Green', 'Blue', 'Brightness']) {
        expect(tester.getRect(find.text(name)).height, lessThan(24));
        expect(tester.getRect(find.text(name)).bottom, lessThan(histogram.top + 48));
      }
      final ground = tester.widget<ColoredBox>(find.byKey(const ValueKey('histogram-ground')));
      expect(ground.color, Theme.of(tester.element(find.text('Red'))).colorScheme.surface.withValues(alpha: 0.2));
      // Nothing less transparent lies behind it.
      final behind = find.ancestor(of: find.byType(HistogramView), matching: find.byType(Material));
      final panel = find.descendant(of: find.byType(DetailsPanel), matching: behind, matchRoot: true);
      expect(tester.widgetList<Material>(panel).every((ground) => ground.type == MaterialType.transparency), isTrue);
    });
  }

  testWidgets('NFR-18 a screen reader does not hear that the photo on the next page is broken', (tester) async {
    final handle = tester.ensureSemantics();
    photos
      ..unreadable = {2, 3}
      ..videos = {3};
    await open(tester);
    expect(find.bySemanticsLabel('Photo 1 of 5'), findsOneWidget);
    await drag(tester, const Offset(-120, 0));
    expect(find.text('This photo cannot be shown.'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Photo 2 of 5.*This photo cannot be shown', dotAll: true)), findsOneWidget);
    // A broken video says so when it is played.
    await drag(tester, const Offset(-120, 0));
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey(3)), matching: find.byType(Text)), findsNothing);
    handle.dispose();
  });

  testWidgets('NFR-18 a screen reader hears the photo and can turn the page', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    expect(find.bySemanticsLabel('Photo 1 of 5'), findsOneWidget);
    expect(find.bySemanticsLabel('Share'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('9.3 delete, rename, copy and move work on the photo shown', (tester) async {
    await open(tester, index: 1);
    await tester.tap(find.text('Delete'));
    for (final command in ['Rename', 'Copy', 'Move']) {
      await tester.tap(find.text('More'));
      await settle(tester);
      await tester.tap(find.text(command));
      await settle(tester);
    }
    expect(commands.calls, ['delete 2', 'rename 2', 'copy 2', 'move 2']);
  });

  testWidgets('VIE-16 after moving the viewer stays on the photo, unless it is hidden now', (tester) async {
    await open(tester, index: 1);
    await tester.tap(find.text('More'));
    await settle(tester);
    await tester.tap(find.text('Move'));
    photos
      ..ids = [1, 3, 4, 5]
      ..elsewhere.add(2)
      ..changed.add(null);
    await settle(tester);
    await settle(tester);
    expect(shown, [2]);
    await drag(tester, const Offset(-250, 0));
    expect(shown.last, 3);
    await drag(tester, const Offset(250, 0));
    photos
      ..elsewhere.clear()
      ..changed.add(null);
    await settle(tester);
    expect(shown.last, isNot(2));
  });

  testWidgets('ALB-8 a deleted photo can only be restored or deleted for good', (tester) async {
    photos.bin.addAll({7: 1, 8: 2});
    await open(tester, source: const AlbumPhotos(FixedAlbumId(FixedAlbum.recycleBin)));
    for (final label in ['Share', 'Fav./Tags', 'Edit', 'More']) {
      expect(find.text(label), findsNothing);
    }
    await tester.tap(find.text('Restore'));
    await tester.tap(find.text('Delete for good'));
    expect(commands.calls, ['restore 7', 'erase 7']);
  });

  testWidgets('3.6 the map button works only for a photo with a position', (tester) async {
    await open(tester);
    await settle(tester);
    await tester.tap(find.text('Map'));
    expect(commands.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    photos.value = const PlaceValue(43.3, 11.3);
    await open(tester, index: 1);
    await settle(tester);
    await tester.tap(find.text('Map'));
    await settle(tester);
    expect(commands.calls, ['map 2']);
  });

  testWidgets('VIE-11 the bars of the phone hide with the toolbar, but not under another screen', (tester) async {
    final modes = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') modes.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    photos.value = const PlaceValue(43.3, 11.3);
    commands.mapScreen = const Scaffold(body: Text('the map'));
    await open(tester);
    await settle(tester);
    await tester.tap(find.text('Map'));
    await settle(tester);
    expect(find.text('the map'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(modes.last, 'SystemUiMode.edgeToEdge');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(isToolbarShown(tester), isFalse);
    expect(modes.last, 'SystemUiMode.immersiveSticky');
  });

  testWidgets('VIE-11 the bars of the phone are back when the viewer closes just before they hide', (tester) async {
    final modes = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') modes.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final wait in [2500, 2700, 2800, 2900, 2950, 3000, 3100]) {
      await open(tester);
      await tester.pump(Duration(milliseconds: wait));
      await tester.binding.handlePopRoute();
      for (var frame = 0; frame < 60; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(ViewerScreen), findsNothing);
      expect(modes.last, 'SystemUiMode.edgeToEdge', reason: 'closed after $wait ms');
    }
  });

  group('addresses', () {
    setUp(() {
      store.values['viewer.details'] = 'yes';
      for (var id = 1; id <= 5; id++) {
        photos.metadata[id] = PhotoMetadata(latitude: 43.0 + id, longitude: 11);
      }
    });

    /// Lets the address be found.
    Future<void> look(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);
    }

    testWidgets('AUT-22 nothing is sent if the user switched the lookup off', (tester) async {
      await settings.setLooksUpAddresses(value: false);
      await open(tester);
      await look(tester);
      expect(addresses.asked, isEmpty);
    });

    testWidgets('AUT-20, AUT-22, AUT-24 without a question the address is looked up and stored', (tester) async {
      await open(tester);
      await look(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(addresses.asked, ['44.0 11.0 en']);
      expect(photos.addresses, {1: 'Via Roma 12'});
    });

    testWidgets('AUT-23, AUT-25 only photos looked at are asked for, and a failure is tried again', (tester) async {
      addresses.failure = PlatformException(code: 'IOException');
      await open(tester);
      // Passed by before the lookup begins.
      await drag(tester, const Offset(-300, 0), milliseconds: 50);
      await look(tester);
      expect(addresses.asked, ['45.0 11.0 en']);
      expect(photos.addresses, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      addresses.failure = null;
      await tester.pumpWidget(const SizedBox());
      await open(tester, index: 1);
      await look(tester);
      expect(addresses.asked, hasLength(2));
      expect(photos.addresses, {2: 'Via Roma 12'});
    });
  });
}
