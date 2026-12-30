import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/details_panel.dart';
import 'package:simplyphoto/features/viewer/motion_controller.dart';
import 'package:simplyphoto/features/viewer/photo_page.dart';
import 'package:simplyphoto/features/viewer/twist_hint.dart';
import 'package:simplyphoto/features/viewer/video_controller.dart';
import 'package:simplyphoto/features/viewer/video_layer.dart';
import 'package:simplyphoto/features/viewer/viewer_controller.dart';
import 'package:simplyphoto/features/viewer/volume_controller.dart';
import 'package:simplyphoto/features/viewer/wallpaper_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/video_playback.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/motion_badge.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_hero.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/pinch_recognizer.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/star_icon.dart';

/// Space between two pages while turning.
const double _pageGap = 16;

/// How long a movement takes (LOK-3).
const _movement = Duration(milliseconds: 220);

/// The way into the viewer: the gallery stays visible behind it while the photo grows and shrinks (LOK-2).
PageRoute<void> viewerRoute(WidgetBuilder builder) => PageRouteBuilder<void>(
  settings: staysWhilePinned,
  opaque: false,
  transitionDuration: const Duration(milliseconds: 250),
  reverseTransitionDuration: const Duration(milliseconds: 250),
  pageBuilder: (context, _, _) => builder(context),
);

/// One photo or video on the whole screen (9).
class ViewerScreen extends StatefulWidget {
  /// Creates the viewer for the photos [list] of [source], beginning at [index].
  const ViewerScreen({
    required this.photos,
    required this.store,
    required this.settings,
    required this.stars,
    required this.commands,
    required this.actions,
    required this.openVideo,
    required this.addresses,
    required this.source,
    required this.order,
    required this.list,
    required this.index,
    required this.heroScope,
    required this.onShown,
    required this.onSettings,
    required this.onAbout,
    this.isSlideshow = false,
    super.key,
  });

  /// Where the photos come from.
  final PhotoRepository photos;

  /// Remembers what was open.
  final SettingsStore store;

  /// Times of toolbar and slideshow.
  final AppSettings settings;

  /// The star of each photo.
  final PhotoStars stars;

  /// Share, favourites, tags and properties.
  final PhotoCommands commands;

  /// Edit, wallpaper and screen saver.
  final PhotoActions actions;

  /// Opens videos.
  final VideoOpener openVideo;

  /// Looks up the address for the details.
  final AddressLookup addresses;

  /// Which photos are shown.
  final PhotoSource source;

  /// Their order (VIE-2).
  final SortOrder order;

  /// The photos of the gallery.
  final PhotoList list;

  /// Number of the photo shown first.
  final int index;

  /// Scope of [PhotoHero] in the gallery the viewer was opened from.
  final Object heroScope;

  /// Called with each photo shown, so that the gallery can follow (GAL-9).
  final ValueChanged<PhotoId> onShown;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  /// Whether a slideshow starts at once.
  final bool isSlideshow;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

/// What the fingers do now.
enum _Drag { undecided, page, vertical, volume, pan, twoFingers, ignored }

class _ViewerScreenState extends State<ViewerScreen> with TickerProviderStateMixin {
  static final _log = Logger('ViewerScreen');
  static final _atRest = ValueNotifier(const PhotoView());
  static final _notSliding = ValueNotifier(SlidePose.rest);

  late final ViewerController _controller = ViewerController(
    photos: widget.photos,
    store: widget.store,
    settings: widget.settings,
    source: widget.source,
    order: widget.order,
    list: widget.list,
    index: widget.index,
  );
  late final VideoController _video = VideoController(
    photos: widget.photos,
    open: widget.openVideo,
    onEnded: _controller.videoFinished,
    onFailed: _onVideoFailed,
  );
  late final MotionController _motion = MotionController(
    photos: widget.photos,
    open: widget.openVideo,
    onFailed: () {
      if (mounted) _say(AppLocalizations.of(context).motionFailed);
    },
  );
  late final VolumeController _volume = VolumeController(widget.actions);
  late final AppLifecycleListener _lifecycle;
  late final AnimationController _animation = AnimationController(vsync: this, duration: _movement);
  void Function(double progress)? _animate;
  VoidCallback? _whenAnimated;

  /// How far the pages are moved sideways.
  final _page = ValueNotifier<double>(0);

  /// How far the photo is pulled up to close the viewer.
  final _lift = ValueNotifier<double>(0);
  final _view = ValueNotifier(const PhotoView());
  final _aspects = <int, double>{};

  /// Moves the photo of a slideshow while it is shown (VIE-36).
  late final AnimationController _slider = AnimationController(vsync: this);
  final _slide = ValueNotifier(SlidePose.rest);
  SlideMotion _slideMotion = const SlideMotion(from: SlidePose.rest, to: SlidePose.rest);
  Curve _slideCurve = Curves.linear;
  bool _isSliding = false;

  /// How many photos of slideshows have moved.
  int _slides = 0;

  /// The photo that leaves the screen stays as the slideshow left it, until it is gone.
  final _leftSlide = ValueNotifier(SlidePose.rest);
  PhotoId? _left;

  Size _size = Size.zero;
  PhotoEntry? _shown;
  int _shownIndex = 0;
  bool _isTurning = false;
  bool _isToolbarShown = true;

  bool _isScreenOn = false;

  /// Knows whether another screen lies over the viewer.
  ModalRoute<Object?>? _route;

  final _pointers = <int>{};
  Offset _down = Offset.zero;
  Duration _downTime = Duration.zero;
  Duration _upTime = Duration.zero;
  bool _hadTwoFingers = false;
  bool _swallowsTap = false;
  _Drag _drag = _Drag.undecided;
  TwoFingerGesture _twoFingers = TwoFingerGesture.undecided;
  Offset _start = Offset.zero;
  Offset _last = Offset.zero;
  PhotoView _startView = const PhotoView();
  double _startScale = 1;
  double _startRotation = 0;
  Offset _doubleTap = Offset.zero;

  Timer? _hintTimer;
  final _hinted = <int>{};
  bool _isHintShown = false;

  @override
  void initState() {
    super.initState();
    _shown = _controller.current;
    _shownIndex = _controller.index;
    _animation
      ..addListener(() => _animate?.call(Curves.easeOut.transform(_animation.value)))
      ..addStatusListener((status) {
        if (status.isCompleted) _finishAnimation();
      });
    _slider.addListener(() => _slide.value = _slideMotion.at(_slideCurve.transform(_slider.value)));
    _controller.addListener(_onController);
    _video.addListener(_onVideo);
    // Leaving the app ends a slideshow and a video (VIE-21, VID-5).
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _controller.stopSlideshow();
        _stopPlaying();
      },
    );
    unawaited(_controller.start());
    if (widget.isSlideshow) {
      _controller.startSlideshow(isAtNext: false);
      _playInSlideshow();
    }
    _lookAtVideo();
    _waitForHint();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_shown case final shown?) widget.onShown(shown.id);
      if (mounted) _startSlide();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.canHideToolbar = !MediaQuery.accessibleNavigationOf(context);
    // Also called when another screen comes to lie over the viewer, and when it is gone.
    _route = ModalRoute.of(context);
    _updateSystemBars();
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _lifecycle.dispose();
    _controller
      ..removeListener(_onController)
      ..dispose();
    _video
      ..removeListener(_onVideo)
      ..dispose();
    _motion.dispose();
    _volume.dispose();
    _animation.dispose();
    _slider.dispose();
    _slide.dispose();
    _leftSlide.dispose();
    _page.dispose();
    _lift.dispose();
    _view.dispose();
    if (_isScreenOn) unawaited(_setScreenOn(on: false));
    super.dispose();
  }

  // State of the controllers

  void _onController() {
    final current = _controller.current;
    if (current == null) {
      // Not simply the top-most screen: the settings may lie over the viewer.
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) Navigator.of(context).removeRoute(route);
      return;
    }
    if (current.id != _shown?.id) {
      final step = _controller.index - _shownIndex;
      _hideHint();
      _view.value = const PhotoView();
      _lift.value = 0;
      _stopPlaying();
      // A slideshow or a button turned the page, not a finger.
      if (!_isTurning && step.abs() == 1 && _size.width > 0) {
        final from = step * _direction * (_size.width + _pageGap);
        _finishAnimation();
        _page.value = from;
        _left = _shown?.id;
        _leftSlide.value = _slide.value;
        _run((progress) => _page.value = from * (1 - progress), whenDone: () => _leftSlide.value = SlidePose.rest);
      }
      _startSlide();
      widget.onShown(current.id);
      _waitForHint();
      _playInSlideshow();
      _lookAtVideo();
    }
    if (_isSliding && !_controller.isSlideshow) {
      _isSliding = false;
      _moveSlide(SlideMotion(from: _slide.value, to: SlidePose.rest), _movement, Curves.easeOut);
    }
    _shown = current;
    _shownIndex = _controller.index;
    if (_isToolbarShown != _controller.isToolbarShown) {
      _isToolbarShown = _controller.isToolbarShown;
      _updateSystemBars();
    }
    _updateScreenOn();
  }

  void _stopPlaying() {
    unawaited(_video.stop());
    unawaited(_motion.stop());
  }

  void _onVideo() => _updateScreenOn();

  /// Moves the photo shown if this is a slideshow, otherwise lets it rest (VIE-36).
  void _startSlide() {
    _isSliding =
        _controller.isSlideshow &&
        widget.settings.pansAndZooms &&
        _controller.current?.kind == PhotoKind.image &&
        !MediaQuery.disableAnimationsOf(context);
    if (_isSliding) {
      final duration = widget.settings.slideshowInterval;
      return _moveSlide(SlideMotion.of(_slides++, duration: duration), duration, Curves.linear);
    }
    _slider.stop();
    _slide.value = SlidePose.rest;
  }

  void _moveSlide(SlideMotion motion, Duration duration, Curve curve) {
    _slideMotion = motion;
    _slideCurve = curve;
    _slider.duration = duration;
    unawaited(_slider.forward(from: 0));
  }

  void _playInSlideshow() {
    final current = _controller.current;
    if (_controller.isSlideshow && current != null && current.kind == PhotoKind.video) {
      unawaited(_video.play(current.id, isSlideshow: true));
    }
  }

  /// The page of a video shows where it goes on (VID-13).
  void _lookAtVideo() {
    final current = _controller.current;
    if (current != null && current.kind == PhotoKind.video) unawaited(_video.look(current.id));
  }

  /// Whether the video of this page is running, on which fingers do something else (VID-10, VID-11).
  bool get _isPlaying => _video.state == VideoState.playing && _video.video == _controller.current?.id;

  void _onVideoFailed() {
    if (_controller.isSlideshow) return _controller.videoFinished();
    if (mounted) _say(AppLocalizations.of(context).videoFailed);
  }

  /// The bars hide with the toolbar, but not under another screen that lies over the viewer.
  void _updateSystemBars() {
    // Asked at once, as the toolbar may hide while the closed viewer is still fading away.
    final isOnTop = _route?.isCurrent ?? true;
    unawaited(_showSystemBars(shown: _controller.isToolbarShown || !isOnTop));
  }

  Future<void> _showSystemBars({required bool shown}) async {
    try {
      await widget.actions.showSystemBars(shown: shown);
    } on PlatformException catch (e, s) {
      _log.warning('The bars of the phone cannot be shown or hidden', e, s);
    }
  }

  void _updateScreenOn() {
    final on = _controller.isSlideshow || _video.state == VideoState.playing;
    if (on == _isScreenOn) return;
    _isScreenOn = on;
    unawaited(_setScreenOn(on: on));
  }

  Future<void> _setScreenOn({required bool on}) async {
    try {
      await widget.actions.keepScreenOn(on: on);
    } on PlatformException catch (e, s) {
      _log.warning('The screen cannot be kept on', e, s);
    }
  }

  // Hint for twisting (VIE-10)

  void _waitForHint() {
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(seconds: 2), () {
      final current = _controller.current;
      if (!mounted || current == null || current.kind != PhotoKind.image) return;
      final isBusy = _controller.isSlideshow || _controller.isDetailsOpen || _view.value.isZoomed;
      final isCovered = !(ModalRoute.of(context)?.isCurrent ?? true);
      if (_controller.hasTwisted || isBusy || isCovered || !_hinted.add(current.id.value)) return;
      setState(() => _isHintShown = true);
    });
  }

  void _hideHint() {
    _hintTimer?.cancel();
    if (_isHintShown) setState(() => _isHintShown = false);
  }

  // Movements

  int get _direction => Directionality.of(context) == TextDirection.ltr ? 1 : -1;

  ViewGeometry get _geometry =>
      ViewGeometry(width: _size.width, height: _size.height, aspect: _aspects[_controller.current?.id.value] ?? 1);

  void _run(void Function(double progress) animate, {VoidCallback? whenDone}) {
    _finishAnimation();
    if (MediaQuery.disableAnimationsOf(context)) {
      animate(1);
      whenDone?.call();
      return;
    }
    _animate = animate;
    _whenAnimated = whenDone;
    unawaited(_animation.forward(from: 0));
  }

  /// Brings a movement to its end at once, as when the next touch comes (LOK-3).
  void _finishAnimation() {
    final (animate, whenDone) = (_animate, _whenAnimated);
    if (animate == null) return;
    _animate = null;
    _whenAnimated = null;
    _animation.stop();
    animate(1);
    whenDone?.call();
  }

  void _moveView(PhotoView to) {
    final from = _view.value;
    double between(double a, double b, double progress) => a + (b - a) * progress;
    _run(
      (progress) => _view.value = PhotoView(
        zoom: between(from.zoom, to.zoom, progress),
        x: between(from.x, to.x, progress),
        y: between(from.y, to.y, progress),
        angle: between(from.angle, to.angle, progress),
      ),
    );
  }

  PhotoView _allowed({required double zoom, required double x, required double y, required double angle}) {
    final allowedZoom = zoom.clamp(1.0, maxZoom);
    final (allowedX, allowedY) = _geometry.clampOffset(x, y, angle: angle, zoom: allowedZoom);
    return PhotoView(zoom: allowedZoom, x: allowedX, y: allowedY, angle: angle);
  }

  /// The view zoomed to [zoom] so that what is under [from] comes to lie under [to].
  static PhotoView _zoomedAround(PhotoView view, double zoom, {required Offset from, required Offset to}) {
    final factor = zoom / view.zoom;
    return PhotoView(
      zoom: zoom,
      x: to.dx - (from.dx - view.x) * factor,
      y: to.dy - (from.dy - view.y) * factor,
      angle: view.angle,
    );
  }

  Offset _fromCentre(Offset point) => point - _size.center(Offset.zero);

  void _turnPage(int step) {
    if (!_controller.canMove(step)) {
      final from = _page.value;
      return _run((progress) => _page.value = from * (1 - progress));
    }
    final from = _page.value;
    final to = -step * _direction * (_size.width + _pageGap);
    _run(
      (progress) => _page.value = from + (to - from) * progress,
      whenDone: () {
        _isTurning = true;
        _controller.move(step);
        _isTurning = false;
        _page.value = 0;
      },
    );
  }

  void _turnView(int quarters) {
    final view = _view.value;
    final angle = (nearestQuarter(view.angle) + quarters) * math.pi / 2;
    _moveView(_allowed(zoom: 1, x: 0, y: 0, angle: angle));
  }

  void _close() => unawaited(Navigator.of(context).maybePop());

  // Fingers

  void _onPointerDown(PointerDownEvent event) {
    if (_pointers.isEmpty) {
      _down = event.localPosition;
      _downTime = event.timeStamp;
      _hadTwoFingers = false;
      _swallowsTap = false;
    }
    _pointers.add(event.pointer);
    if (_pointers.length > 1) {
      _hadTwoFingers = true;
      unawaited(_motion.stop());
    }
    _hideHint();
    if (_controller.isSlideshow) {
      // Any touch stops it (VIE-21), and does nothing else.
      _controller.stopSlideshow();
      _swallowsTap = true;
    }
  }

  void _onPointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    _upTime = event.timeStamp;
    _motion.release();
    if (_pointers.isEmpty) _waitForHint();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _finishAnimation();
    _start = _last = details.localFocalPoint;
    _startView = _view.value;
    _twoFingers = TwoFingerGesture.undecided;
    _drag = details.pointerCount > 1
        ? _Drag.twoFingers
        : _hadTwoFingers && !_startView.isZoomed
        ? _Drag.ignored
        : _Drag.undecided;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_drag == _Drag.twoFingers) return _onTwoFingers(details);
    _last = details.localFocalPoint;
    final moved = _last - _start;
    final whole = _last - _down;
    if (_drag == _Drag.undecided) {
      _drag = _startView.isZoomed
          ? _Drag.pan
          : whole.dx.abs() > whole.dy.abs()
          ? _Drag.page
          : _isPlaying
          ? _Drag.volume
          : _Drag.vertical;
      if (_drag == _Drag.volume) unawaited(_volume.begin());
    }
    switch (_drag) {
      case _Drag.page:
        final step = moved.dx * _direction < 0 ? 1 : -1;
        _page.value = _controller.canMove(step) ? moved.dx : moved.dx * 0.25;
      case _Drag.vertical:
        if (!_controller.isDetailsOpen) _lift.value = math.min(0, moved.dy);
      case _Drag.volume:
        // From silence to the loudest in a bit more than half of the screen.
        if (_size.height > 0) _volume.move(-moved.dy / (_size.height * 0.6));
      case _Drag.pan:
        _view.value = _allowed(
          zoom: _startView.zoom,
          x: _startView.x + moved.dx,
          y: _startView.y + moved.dy,
          angle: _startView.angle,
        );
      case _Drag.undecided || _Drag.twoFingers || _Drag.ignored:
        break;
    }
  }

  void _onTwoFingers(ScaleUpdateDetails details) {
    if (_twoFingers == TwoFingerGesture.undecided) {
      final canTwist = _controller.current?.kind == PhotoKind.image;
      _twoFingers = twoFingerGestureOf(scale: details.scale, rotation: canTwist ? details.rotation : 0);
      // The photo follows from here on, without a jump.
      _startScale = details.scale;
      _startRotation = details.rotation;
      _start = details.localFocalPoint;
    }
    switch (_twoFingers) {
      case TwoFingerGesture.undecided:
        return;
      case TwoFingerGesture.pinch:
        final zoom = (_startView.zoom * details.scale / _startScale).clamp(0.6, maxZoom);
        _view.value = _zoomedAround(
          _startView,
          zoom,
          from: _fromCentre(_start),
          to: _fromCentre(details.localFocalPoint),
        );
      case TwoFingerGesture.twist:
        _view.value = PhotoView(angle: _startView.angle + details.rotation - _startRotation);
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    final drag = _drag;
    _drag = _Drag.ignored;
    // One more or one less finger touches now, so this was no swipe.
    final isOver = details.pointerCount == 0;
    final view = _view.value;
    switch (drag) {
      case _Drag.page || _Drag.vertical:
        final whole = _last - _down;
        final swipe = isOver
            ? swipeOf(dx: whole.dx, dy: whole.dy, duration: _upTime - _downTime, width: _size.width)
            : ViewerSwipe.none;
        drag == _Drag.page ? _endPageDrag(swipe) : _endVerticalDrag(swipe);
      case _Drag.volume:
        _volume.end();
      case _Drag.pan:
        if (!isOver) return;
        final flight = details.velocity.pixelsPerSecond * 0.12;
        if (flight.distance < 8) return;
        _moveView(_allowed(zoom: view.zoom, x: view.x + flight.dx, y: view.y + flight.dy, angle: view.angle));
      case _Drag.twoFingers:
        switch (_twoFingers) {
          case TwoFingerGesture.undecided:
            return;
          case TwoFingerGesture.pinch:
            _moveView(_allowed(zoom: view.zoom, x: view.x, y: view.y, angle: view.angle));
          case TwoFingerGesture.twist:
            _turnView(0);
            unawaited(_controller.twisted());
        }
      case _Drag.undecided || _Drag.ignored:
        return;
    }
  }

  void _endPageDrag(ViewerSwipe swipe) => _turnPage(switch (swipe) {
    ViewerSwipe.left => _direction,
    ViewerSwipe.right => -_direction,
    _ => 0,
  });

  void _endVerticalDrag(ViewerSwipe swipe) {
    if (swipe == ViewerSwipe.up && !_controller.isDetailsOpen) return _close();
    if (swipe == ViewerSwipe.up) unawaited(_controller.setDetailsOpen(isOpen: false));
    if (swipe == ViewerSwipe.down) unawaited(_controller.setDetailsOpen(isOpen: true));
    final from = _lift.value;
    if (from != 0) _run((progress) => _lift.value = from * (1 - progress));
  }

  void _onTap() {
    if (_swallowsTap) return;
    if (_motion.photo != null) return unawaited(_motion.stop());
    final current = _controller.current;
    if (current != null && _video.video == current.id && _video.toggle()) return _controller.hideToolbar();
    _controller.toggleToolbar();
  }

  void _onHold({required bool isHeld}) {
    if (isHeld && _swallowsTap) return;
    unawaited(_video.hold(isHeld: isHeld));
  }

  /// Plays the clip of the photo shown, in a loop while it is held (VIE-32), otherwise once (VIE-33).
  void _playMotion({required bool isHeld}) {
    final current = _controller.current;
    if (current == null || !current.isMotion) return;
    // The finger that stopped a slideshow does nothing else, and with two fingers it is a pinch.
    if (isHeld && (_swallowsTap || _pointers.length != 1)) return;
    unawaited(_motion.play(current.id, isHeld: isHeld));
  }

  void _onDoubleTap() {
    if (_swallowsTap) return;
    final view = _view.value;
    final zoom = _geometry.doubleTapZoom(angle: view.angle, zoom: view.zoom);
    final point = _fromCentre(_doubleTap);
    final to = _zoomedAround(view, zoom, from: point, to: point);
    _moveView(_allowed(zoom: zoom, x: to.x, y: to.y, angle: view.angle));
  }

  // Tools

  /// Whether the photo is in the library. Another app may show one that is not (VIE-23).
  bool get _isStored => !(_controller.current?.id.isForeign ?? false);

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _command(Future<bool> Function(BuildContext context, List<PhotoId> ids) command) {
    final current = _controller.current;
    if (current == null) return;
    _stopPlaying();
    unawaited(command(context, [current.id]));
  }

  /// A command that asks first. The toolbar waits for the answer, so that the next photo can be deleted at once.
  void _delete(Future<bool> Function(BuildContext context, List<PhotoId> ids) command) =>
      _command((context, ids) => _controller.keepToolbarDuring(() => command(context, ids)));

  void _showInMap() => _command((context, ids) async {
    await widget.commands.showInMap(context, ids);
    return true;
  });

  /// Moves the photo away. The viewer stays on it (VIE-16).
  Future<bool> _move(BuildContext context, List<PhotoId> ids) {
    ids.forEach(_controller.keep);
    return widget.commands.move(context, ids);
  }

  /// Does something with the photo shown. A failure is told to the user.
  Future<void> _act(Future<void> Function(PhotoAddress photo) action) async {
    final current = _controller.current;
    if (current == null) return;
    final texts = AppLocalizations.of(context);
    _stopPlaying();
    try {
      await action(await widget.photos.address(current.id));
    } on Exception catch (e, s) {
      _log.warning('A photo could not be handed over', e, s);
      if (mounted) _say(texts.actionFailed);
    }
  }

  Future<void> _edit() => _act((photo) async {
    final hasEditor = await widget.actions.edit(photo);
    if (!hasEditor && mounted) _say(AppLocalizations.of(context).noEditor);
  });

  Future<void> _openMenu() async {
    _controller.menuOpened();
    final texts = AppLocalizations.of(context);
    final isImage = _controller.current?.kind == PhotoKind.image;
    final isStored = _isStored;
    final chosen = await showMenuSheet<VoidCallback>(
      context,
      children: [
        _menuItem(Icons.play_arrow, texts.slideshow, () => _controller.startSlideshow(isAtNext: true)),
        _detailsItem(texts),
        _menuItem(Icons.rotate_90_degrees_cw_outlined, texts.turn, () => _turnView(1), isEnabled: isImage),
        ..._motionItems(texts),
        _menuItem(
          Icons.drive_file_rename_outline,
          texts.rename,
          () => _command((context, ids) => widget.commands.rename(context, ids.first)),
          isEnabled: isStored,
        ),
        _menuItem(Icons.copy_outlined, texts.copyTo, () => _command(widget.commands.copy), isEnabled: isStored),
        _menuItem(Icons.drive_file_move_outlined, texts.moveTo, () => _command(_move), isEnabled: isStored),
        _menuItem(Icons.sell_outlined, texts.setTags, () => _command(widget.commands.setTags), isEnabled: isStored),
        if (widget.source case AlbumPhotos(album: PersonAlbumId(:final person)))
          _menuItem(
            Icons.face_outlined,
            texts.useAsMainFace,
            () => _command((context, ids) => widget.commands.useAsMainFace(context, person, ids.single)),
          ),
        _menuItem(Icons.wallpaper, texts.setAs, () => unawaited(_setAs()), isEnabled: isImage),
        _menuItem(
          Icons.edit_note,
          texts.editProperties,
          () => _command(widget.commands.editProperties),
          isEnabled: isStored,
        ),
        _menuItem(Icons.settings_outlined, texts.settings, widget.onSettings),
        _menuItem(Icons.help_outline, texts.about, widget.onAbout),
      ],
    );
    if (mounted) chosen?.call();
  }

  /// The way to play the clip without holding (VIE-33).
  List<Widget> _motionItems(AppLocalizations texts) => [
    if (_controller.current?.isMotion ?? false)
      _menuItem(Icons.motion_photos_on_outlined, texts.playMotion, () => _playMotion(isHeld: false)),
  ];

  Widget _detailsItem(AppLocalizations texts) => _menuItem(
    Icons.info_outline,
    texts.details,
    () => unawaited(_controller.setDetailsOpen(isOpen: !_controller.isDetailsOpen)),
    isChecked: _controller.isDetailsOpen,
  );

  Future<void> _openPinnedMenu() {
    _controller.menuOpened();
    final texts = AppLocalizations.of(context);
    return showPinnedMenu(context, onAbout: widget.onAbout, items: [_detailsItem(texts), ..._motionItems(texts)]);
  }

  Widget _menuItem(IconData icon, String title, VoidCallback action, {bool isEnabled = true, bool isChecked = false}) =>
      Builder(
        builder: (context) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          trailing: isChecked ? const Icon(Icons.check) : null,
          selected: isChecked,
          enabled: isEnabled,
          onTap: () => Navigator.pop(context, action),
        ),
      );

  Future<void> _setAs() async {
    final texts = AppLocalizations.of(context);
    var hasScreenSaver = false;
    try {
      hasScreenSaver = await widget.actions.hasScreenSaver();
    } on PlatformException catch (e, s) {
      _log.warning('It is not known whether there is a screen saver', e, s);
    }
    if (!mounted) return;
    final chosen = await showMenuSheet<VoidCallback>(
      context,
      title: texts.setAs,
      children: [
        _menuItem(Icons.wallpaper, texts.wallpaper, () => unawaited(_openWallpaper())),
        if (hasScreenSaver && _isStored)
          _menuItem(Icons.nightlight_outlined, texts.screenSaver, () => unawaited(_setScreenSaver())),
      ],
    );
    if (mounted) chosen?.call();
  }

  Future<void> _openWallpaper() async {
    final current = _controller.current;
    if (current == null) return;
    final done = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (context) => WallpaperScreen(
          photos: widget.photos,
          actions: widget.actions,
          entry: current,
          aspect: _aspects[current.id.value] ?? 1,
        ),
      ),
    );
    if ((done ?? false) && mounted) _say(AppLocalizations.of(context).wallpaperDone);
  }

  Future<void> _setScreenSaver() async {
    final texts = AppLocalizations.of(context);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(texts.screenSaver),
        content: SingleChildScrollView(child: Text(texts.screenSaverText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.openPage)),
        ],
      ),
    );
    if (agreed ?? false) await _act(widget.actions.setScreenSaver);
  }

  // Building

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    final theme = Theme.of(context);
    final bars = theme.brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;
    return AnnotatedRegion(
      value: bars.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => PopScope<void>(
            // Back closes the details first (NAV-2).
            canPop: !_controller.isDetailsOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) {
                unawaited(_showSystemBars(shown: true));
              } else {
                unawaited(_controller.setDetailsOpen(isOpen: false));
              }
            },
            child: Listener(
              onPointerDown: _onPointerDown,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerUp,
              child: RawGestureDetector(
                gestures: {
                  PinchRecognizer: GestureRecognizerFactoryWithHandlers<PinchRecognizer>(PinchRecognizer.new, (
                    recognizer,
                  ) {
                    recognizer
                      ..onStart = _onScaleStart
                      ..onUpdate = _onScaleUpdate
                      ..onEnd = _onScaleEnd;
                  }),
                },
                child: LayoutBuilder(
                  builder: (context, box) {
                    _size = box.biggest;
                    return _controller.current == null
                        ? ColoredBox(color: theme.colorScheme.surface)
                        : _buildLayers(context, route);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLayers(BuildContext context, Animation<double> route) {
    final ground = Theme.of(context).colorScheme.surface;
    final isWide = _size.width > _size.height;
    final padding = MediaQuery.paddingOf(context);
    final bottom = isWide || !_controller.isToolbarShown ? padding.bottom : photoToolbarHeight + padding.bottom;
    return Stack(
      fit: StackFit.expand,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([route, _lift]),
          builder: (context, _) => ColoredBox(
            key: const ValueKey('viewer-ground'),
            color: ground.withValues(alpha: route.value * (1 - _liftShare)),
          ),
        ),
        FadeTransition(opacity: route, child: _buildPages(context)),
        _buildVideoControls(bottom: bottom),
        VideoSigns(controller: _video, volume: _volume),
        _buildDetails(isWide: isWide),
        Align(
          alignment: AlignmentDirectional.topStart,
          child: FadeTransition(opacity: route, child: _buildBack()),
        ),
        Align(
          alignment: AlignmentDirectional.topEnd,
          child: FadeTransition(opacity: route, child: _buildMotionBadge()),
        ),
        if (_isHintShown)
          TwistHint(
            onDone: () {
              if (mounted) setState(() => _isHintShown = false);
            },
          ),
        Align(
          alignment: isWide ? AlignmentDirectional.centerEnd : Alignment.bottomCenter,
          child: FadeTransition(
            opacity: route,
            child: _buildToolbar(isVertical: isWide),
          ),
        ),
      ],
    );
  }

  double get _liftShare => _size.height <= 0 ? 0 : (-_lift.value / (_size.height * 0.6)).clamp(0, 1);

  Widget _buildPages(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final (list, index) = (_controller.photos, _controller.index);
    final isVideo = _controller.current?.kind == PhotoKind.video;
    final isMotion = _controller.current?.isMotion ?? false;
    final number = isVideo ? texts.videoNumber(index + 1, list.length) : texts.photoNumber(index + 1, list.length);
    return Semantics(
      label: isMotion ? '$number, ${texts.motionPhoto}' : number,
      image: true,
      customSemanticsActions: {
        if (_controller.canMove(1)) CustomSemanticsAction(label: texts.nextPhoto): () => _controller.move(1),
        if (_controller.canMove(-1)) CustomSemanticsAction(label: texts.previousPhoto): () => _controller.move(-1),
      },
      child: ListenableBuilder(
        listenable: _video,
        builder: (context, pages) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTap,
          onDoubleTapDown: (details) => _doubleTap = details.localPosition,
          onDoubleTap: _onDoubleTap,
          // Only where it does something, as a finger that rests on a photo may still become a swipe.
          onLongPressStart: isMotion
              ? (_) => _playMotion(isHeld: true)
              : _isPlaying
              ? (_) => _onHold(isHeld: true)
              : null,
          onLongPressEnd: _isPlaying ? (_) => _onHold(isHeld: false) : null,
          onLongPressCancel: _isPlaying ? () => _onHold(isHeld: false) : null,
          child: pages,
        ),
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (var i = index - 1; i <= index + 1; i++)
                if (i >= 0 && i < list.length)
                  ExcludeSemantics(
                    key: ValueKey(list.ids[i]),
                    excluding: i != index,
                    child: _buildPage(list[i], place: i - index),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPage(PhotoEntry entry, {required int place}) {
    final isCurrent = place == 0;
    return ListenableBuilder(
      listenable: isCurrent ? Listenable.merge([_page, _lift]) : _page,
      builder: (context, page) => Transform.translate(
        offset: Offset(place * _direction * (_size.width + _pageGap) + _page.value, isCurrent ? _lift.value : 0),
        child: Transform.scale(scale: isCurrent ? 1 - 0.4 * _liftShare : 1, child: page),
      ),
      child: ListenableBuilder(
        listenable: _video,
        builder: (context, _) => PhotoPage(
          photos: widget.photos,
          entry: entry,
          view: isCurrent ? _view : _atRest,
          slide: isCurrent
              ? _slide
              : entry.id == _left
              ? _leftSlide
              : _notSliding,
          isCurrent: isCurrent,
          playedAspect: _video.video == entry.id ? _video.playback?.aspect : null,
          onAspect: (aspect) => _aspects[entry.id.value] = aspect,
          wrap: (picture) {
            final moving = entry.kind == PhotoKind.video
                ? VideoPicture(controller: _video, id: entry.id)
                : entry.isMotion
                ? MotionPicture(controller: _motion, id: entry.id)
                : null;
            final whole = moving == null ? picture : Stack(fit: StackFit.expand, children: [picture, moving]);
            // The same widgets on every page, so that a page keeps its state when it becomes the current one.
            return HeroMode(
              enabled: isCurrent,
              child: PhotoHero(
                scope: widget.heroScope,
                photos: widget.photos,
                id: entry.id,
                modified: entry.modified,
                child: whole,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildVideoControls({required double bottom}) {
    final current = _controller.current;
    if (current == null || current.kind != PhotoKind.video) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: _page,
      builder: (context, page, child) => Transform.translate(offset: Offset(page, 0), child: child),
      child: VideoControls(
        controller: _video,
        id: current.id,
        bottom: bottom,
        onPlay: () {
          _controller.hideToolbar();
          unawaited(_video.play(current.id, isSlideshow: false));
        },
        onClose: () {
          unawaited(_video.stop());
          // At once, also if the details are open.
          Navigator.of(context).pop();
        },
      ),
    );
  }

  Widget _buildDetails({required bool isWide}) {
    final current = _controller.current;
    return Align(
      alignment: isWide ? AlignmentDirectional.centerStart : Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: _movement,
        child: current == null || !_controller.isDetailsOpen
            ? const SizedBox.shrink()
            : ConstrainedBox(
                constraints: isWide
                    ? BoxConstraints(maxWidth: math.min(_size.width * 0.5, 440), minHeight: _size.height)
                    : BoxConstraints(maxHeight: _size.height * 0.6),
                child: DetailsPanel(
                  photos: widget.photos,
                  settings: widget.store,
                  addresses: widget.addresses,
                  entry: current,
                  onClose: () {
                    _controller.showToolbar();
                    unawaited(_controller.setDetailsOpen(isOpen: false));
                  },
                ),
              ),
      ),
    );
  }

  /// Shows [child] while [isShown]. It neither takes taps nor is read out otherwise.
  Widget _fade(Widget child, {required bool isShown}) => IgnorePointer(
    ignoring: !isShown,
    child: ExcludeSemantics(
      excluding: !isShown,
      child: AnimatedOpacity(opacity: isShown ? 1 : 0, duration: _movement, child: child),
    ),
  );

  /// The way back to the gallery (VIE-30). The details have an arrow of their own in the same corner.
  Widget _buildBack() => _fade(
    isShown: _controller.isToolbarShown && !_controller.isDetailsOpen,
    SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: IconButton(
          key: const ValueKey('viewer-back'),
          tooltip: AppLocalizations.of(context).back,
          style: IconButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          onPressed: _close,
          icon: const Icon(Icons.arrow_back),
        ),
      ),
    ),
  );

  /// In the corner opposite to the way back (VIE-31). Touches go through it to the photo.
  Widget _buildMotionBadge() => IgnorePointer(
    child: ExcludeSemantics(
      child: AnimatedOpacity(
        opacity: _controller.isToolbarShown && !_controller.isDetailsOpen && (_controller.current?.isMotion ?? false)
            ? 1
            : 0,
        duration: _movement,
        child: const SafeArea(
          child: Padding(padding: EdgeInsets.all(12), child: MotionBadge(size: 24)),
        ),
      ),
    ),
  );

  Widget _buildToolbar({required bool isVertical}) {
    final texts = AppLocalizations.of(context);
    return _fade(
      isShown: _controller.isToolbarShown,
      ListenableBuilder(
        listenable: widget.stars,
        builder: (context, _) => PhotoToolbar(
          isVertical: isVertical,
          buttons: PinnedScope.of(context)
              ? _buildPinnedButtons(texts)
              : _controller.isRecycleBin
              ? _buildBinButtons(texts)
              : _buildButtons(texts),
        ),
      ),
    );
  }

  List<ToolbarButton> _buildButtons(AppLocalizations texts) => [
    ToolbarButton(icon: Icons.share_outlined, label: texts.share, onPressed: () => _command(widget.commands.share)),
    if (_controller.current case final current?)
      ToolbarButton(
        picture: StarIcon(marks: widget.stars.of(current.id)),
        label: texts.favTags,
        description: StarIcon.describe(widget.stars.of(current.id), texts),
        onPressed: _isStored ? () => _command(widget.commands.toggleFavourite) : null,
        onLongPress: _isStored ? () => _command(widget.commands.setTags) : null,
      ),
    ToolbarButton(
      icon: Icons.location_on_outlined,
      label: texts.tabMap,
      description: texts.showInMap,
      onPressed: _controller.hasPosition ? _showInMap : null,
    ),
    ToolbarButton(icon: Icons.edit_outlined, label: texts.edit, onPressed: () => unawaited(_edit())),
    ToolbarButton(
      icon: Icons.delete_outline,
      label: texts.delete,
      onPressed: _isStored ? () => _delete(widget.commands.delete) : null,
    ),
    ToolbarButton(icon: Icons.more_vert, label: texts.more, onPressed: () => unawaited(_openMenu())),
  ];

  /// Nothing that changes a photo or hands it on (PIN-3).
  List<ToolbarButton> _buildPinnedButtons(AppLocalizations texts) => [
    if (!_controller.isRecycleBin)
      ToolbarButton(
        icon: Icons.play_arrow,
        label: texts.slideshow,
        onPressed: () => _controller.startSlideshow(isAtNext: true),
      ),
    ToolbarButton(icon: Icons.more_vert, label: texts.more, onPressed: () => unawaited(_openPinnedMenu())),
  ];

  /// A deleted photo can only be restored or deleted for good (ALB-8).
  List<ToolbarButton> _buildBinButtons(AppLocalizations texts) => [
    ToolbarButton(
      icon: Icons.restore_from_trash_outlined,
      label: texts.restore,
      onPressed: () => _command(widget.commands.restore),
    ),
    ToolbarButton(
      icon: Icons.delete_forever_outlined,
      label: texts.deleteForGood,
      onPressed: () => _delete(widget.commands.erase),
    ),
  ];
}
