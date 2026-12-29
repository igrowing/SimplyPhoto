import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';

/// Builds the photos of [album]. While the user swipes, a second one that is not [isCurrent] is seen beside it.
typedef AlbumBuilder = Widget Function(BuildContext context, Album album, {required bool isCurrent});

/// The opened album. A sideways swipe leads to the one beside it, and bounces where there is none (COL-26).
class AlbumPager extends StatefulWidget {
  /// Shows [album].
  const AlbumPager({
    required this.album,
    required this.besideOf,
    required this.canSwipe,
    required this.onMove,
    required this.builder,
    super.key,
  });

  /// The opened album.
  final Album album;

  /// The album 1 after or -1 before the opened one, `null` at the end.
  final Album? Function(int step) besideOf;

  /// Whether a swipe that begins now leads to another album.
  final bool Function() canSwipe;

  /// Called with the album the user swiped to.
  final ValueChanged<Album> onMove;

  /// Builds an album.
  final AlbumBuilder builder;

  @override
  State<AlbumPager> createState() => _AlbumPagerState();
}

class _AlbumPagerState extends State<AlbumPager> with SingleTickerProviderStateMixin {
  /// How far an album without a neighbour follows the finger.
  static const _resistance = 0.25;

  /// How far it jumps at least after a swipe, so that also a short flick shows that this is the end.
  static const _bounce = 40.0;

  late final _settling = AnimationController(vsync: this, duration: const Duration(milliseconds: 250), value: 1)
    ..addListener(_settle);

  /// Place of the opened album, more than 0 if it is moved to the right.
  double _offset = 0;

  /// The places it still passes on its way to 0.
  Animatable<double> _way = ConstantTween(0);

  /// Whether the album fades in, as the user wants less movement (LOK-3).
  bool _isFading = false;

  double _width = 0;
  bool _isDragging = false;
  double _startOffset = 0;
  double _moved = 0;
  Duration? _startTime;
  Duration? _lastTime;

  /// The next album lies at the end of a line of text: at the left in right-to-left languages (NFR-16).
  int get _direction => Directionality.of(context) == TextDirection.ltr ? 1 : -1;

  /// The album that is reached by moving this one by [offset].
  Album? _besideAt(double offset) => offset == 0 ? null : widget.besideOf(offset * _direction < 0 ? 1 : -1);

  @override
  void dispose() {
    _settling.dispose();
    super.dispose();
  }

  void _settle() => setState(() => _offset = _way.evaluate(_settling));

  void _run(Animatable<double> way, {bool isFading = false}) {
    _way = way;
    _isFading = isFading;
    unawaited(_settling.forward(from: 0));
  }

  void _start(DragStartDetails details) {
    _isDragging = widget.canSwipe();
    if (!_isDragging) return;
    _settling.stop();
    _isFading = false;
    _startOffset = _offset;
    _moved = 0;
    _startTime = _lastTime = details.sourceTimeStamp;
  }

  void _update(DragUpdateDetails details) {
    if (!_isDragging) return;
    _moved += details.delta.dx;
    _lastTime = details.sourceTimeStamp;
    final offset = (_startOffset + _moved).clamp(-_width, _width);
    setState(() => _offset = offset == 0 || _besideAt(offset) != null ? offset : offset * _resistance);
  }

  void _end(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    final (start, last) = (_startTime, _lastTime);
    final duration = start == null || last == null ? Duration.zero : last - start;
    // The same as between the photos of the viewer (VIE-6).
    final sign = switch (swipeOf(dx: _moved, dy: 0, duration: duration, width: _width)) {
      ViewerSwipe.left => -1,
      ViewerSwipe.right => 1,
      _ => 0,
    };
    if (sign == 0) return _return();
    final beside = _besideAt(sign.toDouble());
    if (beside == null) return _bounceBack(sign);
    final isStill = MediaQuery.disableAnimationsOf(context);
    // The album swiped to is the opened one from here on, at the place where it is seen now.
    final from = (_offset - sign * _width).clamp(-_width, _width);
    _offset = isStill ? 0 : from;
    widget.onMove(beside);
    _run(isStill ? ConstantTween(0) : _wayFrom(from), isFading: isStill);
  }

  void _cancel() {
    if (!_isDragging) return;
    _isDragging = false;
    _return();
  }

  static Animatable<double> _wayFrom(double from) =>
      Tween<double>(begin: from, end: 0).chain(CurveTween(curve: Curves.easeOut));

  void _return() => _run(MediaQuery.disableAnimationsOf(context) ? ConstantTween(0) : _wayFrom(_offset));

  void _bounceBack(int sign) {
    if (MediaQuery.disableAnimationsOf(context) || _offset.abs() >= _bounce) return _return();
    final peak = sign * _bounce;
    _run(
      TweenSequence([
        TweenSequenceItem(
          tween: Tween(begin: _offset, end: peak).chain(CurveTween(curve: Curves.easeOut)),
          weight: 1,
        ),
        TweenSequenceItem(tween: _wayFrom(peak), weight: 2),
      ]),
    );
  }

  Widget _place(Album album, double left, {required bool isCurrent}) => Positioned(
    // An album keeps its state when it becomes the opened one.
    key: ValueKey(album.id.key),
    left: left,
    top: 0,
    bottom: 0,
    width: _width,
    child: IgnorePointer(
      ignoring: !isCurrent,
      child: ExcludeSemantics(
        excluding: !isCurrent,
        child: Opacity(
          opacity: isCurrent && _isFading ? lerpDouble(0, 1, _settling.value) ?? 1 : 1,
          child: widget.builder(context, album, isCurrent: isCurrent),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _width = box.maxWidth;
      final beside = _besideAt(_offset);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _start,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: _cancel,
        child: Stack(
          children: [
            if (beside != null) _place(beside, _offset - _offset.sign * _width, isCurrent: false),
            _place(widget.album, _offset, isCurrent: true),
          ],
        ),
      );
    },
  );
}
