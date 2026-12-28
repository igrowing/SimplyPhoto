import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

const double _handleHeight = 48;

/// A handle at the end edge that moves through the whole collection (6.3).
class FastScroller extends StatefulWidget {
  /// Creates the scroller over [child], which scrolls with [scroll].
  const FastScroller({
    required this.scroll,
    required this.labelAt,
    required this.bottomPadding,
    required this.child,
    super.key,
  });

  /// The scroll position to show and change.
  final ScrollController scroll;

  /// The label for the photos at a scroll offset.
  final Future<String> Function(double offset) labelAt;

  /// Room below the track, for the toolbar.
  final double bottomPadding;

  /// The content that scrolls.
  final Widget child;

  @override
  State<FastScroller> createState() => _FastScrollerState();
}

class _FastScrollerState extends State<FastScroller> {
  Timer? _hide;
  bool _isVisible = false;
  bool _isDragging = false;
  bool _isAsking = false;
  double _grabbedAt = 0;
  double _grabbedShare = 0;
  double? _askNext;
  String _label = '';

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification && notification.metrics.maxScrollExtent > 0) {
      _show();
      unawaited(_ask(notification.metrics.pixels.clamp(0, notification.metrics.maxScrollExtent)));
    }
    return false;
  }

  void _show() {
    _hide?.cancel();
    if (!_isDragging) {
      _hide = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _isVisible = false);
      });
    }
    if (!_isVisible) setState(() => _isVisible = true);
  }

  /// Moves the handle, grabbed at [_grabbedShare] of its way, by [distance] on a way of [track].
  void _dragBy(double distance, double track) {
    final share = (_grabbedShare + distance / math.max(1, track - _handleHeight)).clamp(0.0, 1.0);
    widget.scroll.jumpTo(share * widget.scroll.position.maxScrollExtent);
  }

  /// Asks for the label. While one answer is awaited only the latest place counts.
  Future<void> _ask(double offset) async {
    _askNext = offset;
    if (_isAsking) return;
    _isAsking = true;
    while (_askNext != null && mounted) {
      final next = _askNext ?? 0;
      _askNext = null;
      final label = await widget.labelAt(next);
      if (mounted) setState(() => _label = label);
    }
    _isAsking = false;
  }

  void _endDrag() {
    setState(() => _isDragging = false);
    _show();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: LayoutBuilder(
        builder: (context, box) {
          final track = math.max(_handleHeight, box.maxHeight - widget.bottomPadding);
          return Stack(
            children: [
              Positioned.fill(child: widget.child),
              Positioned.fill(
                bottom: widget.bottomPadding,
                child: ListenableBuilder(
                  listenable: widget.scroll,
                  builder: (context, child) => Align(alignment: AlignmentDirectional(1, _share * 2 - 1), child: child),
                  child: _buildHandle(colors, gripWidth: math.max(48, box.maxWidth / 10), track: track),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// The handle and its label. Only they take touches: the rest of the edge belongs to the photos (GAL-15).
  Widget _buildHandle(ColorScheme colors, {required double gripWidth, required double track}) => IgnorePointer(
    ignoring: !_isVisible,
    child: GestureDetector(
      key: const ValueKey('fast-scroll'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (details) {
        _isDragging = true;
        _show();
        _grabbedAt = details.globalPosition.dy;
        _grabbedShare = _share;
      },
      onVerticalDragUpdate: (details) => _dragBy(details.globalPosition.dy - _grabbedAt, track),
      onVerticalDragEnd: (_) => _endDrag(),
      onVerticalDragCancel: () {
        if (_isDragging) _endDrag();
      },
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: _isVisible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: gripWidth),
            child: SizedBox(
              height: _handleHeight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_label.isNotEmpty)
                    Flexible(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Text(
                            _label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.onPrimaryContainer),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                  Container(
                    width: 8,
                    margin: const EdgeInsetsDirectional.only(end: 4),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      border: Border.all(color: colors.surface),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  double get _share {
    if (!widget.scroll.hasClients || !widget.scroll.position.hasContentDimensions) return 0;
    final end = widget.scroll.position.maxScrollExtent;
    return end <= 0 ? 0 : (widget.scroll.offset / end).clamp(0, 1);
  }
}
