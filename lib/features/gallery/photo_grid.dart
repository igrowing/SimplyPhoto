import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/photo_hero.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/pinch_recognizer.dart';
import 'package:simplyphoto/shared/star_icon.dart';
import 'package:simplyphoto/shared/video_badge.dart';

/// The grid of square cells. A pinch changes their size (6.1).
class PhotoGrid extends StatefulWidget {
  /// Creates the grid of [list], which must not be empty.
  const PhotoGrid({
    required this.controller,
    required this.photos,
    required this.list,
    required this.scroll,
    required this.bottomPadding,
    required this.gap,
    required this.stars,
    required this.onTap,
    required this.onLongPress,
    required this.onStar,
    required this.onStarLongPress,
    this.showsStars = true,
    this.hasActiveStars = true,
    this.heading,
    this.headingHeight = 0,
    super.key,
  });

  /// State of the gallery.
  final GalleryController controller;

  /// Where previews come from.
  final PhotoRepository photos;

  /// The photos shown.
  final PhotoList list;

  /// Scroll position, shared with the fast scroller.
  final ScrollController scroll;

  /// Room for the toolbar, so that the last row can be scrolled above it.
  final double bottomPadding;

  /// Space between photos in logical pixels.
  final double gap;

  /// The star of each photo.
  final PhotoStars stars;

  /// Called with the number of the photo the user tapped.
  final ValueChanged<int> onTap;

  /// Called with the number of the photo the user pressed long.
  final ValueChanged<int> onLongPress;

  /// Called with the photo whose star the user tapped (GAL-12).
  final ValueChanged<PhotoId> onStar;

  /// Called with the photo whose star the user pressed long (GAL-13).
  final ValueChanged<PhotoId> onStarLongPress;

  /// Whether each photo has its star. Never in the recycle bin.
  final bool showsStars;

  /// Whether the stars can be tapped (GAL-14).
  final bool hasActiveStars;

  /// Lies above the first row and scrolls away with the photos (GAL-37).
  final Widget? heading;

  /// Height of [heading], 0 without one.
  final double headingHeight;

  @override
  State<PhotoGrid> createState() => _PhotoGridState();
}

class _Pinch {
  _Pinch({required this.focus, required this.columns, required this.cell, required this.photo});

  final Offset focus;
  final int columns;
  final double cell;
  final PhotoId photo;
  double scale = 1;
}

class _PhotoGridState extends State<PhotoGrid> with SingleTickerProviderStateMixin {
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  _Pinch? _pinch;
  _Pinch? _ended;
  double _settleFrom = 1;
  Offset _settleFocus = Offset.zero;
  GridGeometry? _grid;
  PhotoList? _list;

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  double get _offset => widget.scroll.hasClients ? widget.scroll.offset : 0;

  void _startPinch(ScaleStartDetails details) {
    final grid = _grid;
    if (grid == null || details.pointerCount < 2) return;
    final focus = details.localFocalPoint;
    final index = grid.indexAt(x: focus.dx, y: focus.dy + _offset, count: widget.list.length);
    _settle.value = 1;
    setState(() => _pinch = _Pinch(focus: focus, columns: grid.columns, cell: grid.cell, photo: widget.list[index].id));
  }

  void _updatePinch(ScaleUpdateDetails details) {
    final pinch = _pinch;
    if (pinch == null || details.pointerCount < 2) return;
    setState(() => pinch.scale = details.scale);
  }

  void _endPinch(ScaleEndDetails details) {
    final pinch = _pinch;
    final grid = _grid;
    if (pinch == null || grid == null) return;
    final columns = columnsAfterPinch(columns: pinch.columns, scale: pinch.scale);
    final settled = GridGeometry(width: grid.width, columns: columns, gap: grid.gap, top: grid.top);
    _settleFrom = (pinch.cell * pinch.scale / settled.cell).clamp(0.5, 2);
    _settleFocus = pinch.focus;
    setState(() {
      _pinch = null;
      _ended = pinch;
    });
    if (columns != pinch.columns) unawaited(widget.controller.setCellWidth(settled.cell));
    if (MediaQuery.disableAnimationsOf(context)) return;
    unawaited(_settle.forward(from: 0));
  }

  /// Columns during a pinch: as many as fit, so that the enlarged grid always fills the width.
  int _columns(double width, double gap) {
    final pinch = _pinch;
    if (pinch == null) return columnsFor(width: width, cellWidth: widget.controller.cellWidth);
    final wanted = pinch.cell * pinch.scale;
    return ((width + gap) / (wanted + gap) - 0.001).ceil().clamp(minColumns, maxColumns);
  }

  /// Keeps the photos the user looks at in view when cells, width or photos change (GAL-5, LIB-7).
  void _keepPlace(GridGeometry next, double height) {
    final before = _grid;
    final list = _list;
    final pinch = _pinch ?? _ended;
    _ended = null;
    _grid = next;
    _list = widget.list;
    if (before == null || list == null || list.isEmpty || !widget.scroll.hasClients) return;
    final isSame = before.columns == next.columns && before.width == next.width && identical(list, widget.list);
    final offset = widget.scroll.offset;
    if (isSame || offset <= 0) return;
    final focus = pinch?.focus ?? Offset(before.width / 2, math.min(height / 2, before.cell / 2));
    final index = before.indexAt(x: focus.dx, y: focus.dy + offset, count: list.length);
    final id = pinch?.photo.value ?? list.ids[index];
    var target = identical(list, widget.list) && list.ids[index] == id ? index : widget.list.ids.indexOf(id);
    if (target < 0) target = math.min(index, widget.list.length - 1);
    final inCell = pinch != null ? next.cell / 2 : focus.dy + offset - before.topOf(index);
    final wanted = next.topOf(target) + inCell / before.cell * (pinch != null ? before.cell : next.cell) - focus.dy;
    final end = math.max(0, next.heightOf(widget.list.length) + widget.bottomPadding - height).toDouble();
    // Before the layout, so that no frame shows the wrong place.
    widget.scroll.position.correctPixels(wanted.clamp(0, end));
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final gap = widget.gap;
    return RawGestureDetector(
      gestures: {
        PinchRecognizer: GestureRecognizerFactoryWithHandlers<PinchRecognizer>(
          () => PinchRecognizer(supportedDevices: const {PointerDeviceKind.touch}),
          (recognizer) {
            recognizer
              ..onStart = _startPinch
              ..onUpdate = _updatePinch
              ..onEnd = _endPinch;
          },
        ),
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final grid = GridGeometry(
            width: box.maxWidth,
            columns: _columns(box.maxWidth, gap),
            gap: gap,
            top: widget.headingHeight,
          );
          _keepPlace(grid, box.maxHeight);
          final list = widget.list;
          final pinch = _pinch;
          return AnimatedBuilder(
            animation: _settle,
            builder: (context, child) => Transform.scale(
              scale: pinch != null
                  ? (pinch.cell * pinch.scale / grid.cell).clamp(0.7, 1.6)
                  : _settleFrom + (1 - _settleFrom) * Curves.easeOut.transform(_settle.value),
              origin: pinch?.focus ?? _settleFocus,
              alignment: Alignment.topLeft,
              child: child,
            ),
            child: CustomScrollView(
              controller: widget.scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (widget.heading case final heading?) SliverToBoxAdapter(child: heading),
                SliverPadding(
                  padding: EdgeInsets.only(bottom: widget.bottomPadding),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: grid.columns,
                      mainAxisSpacing: gap,
                      crossAxisSpacing: gap,
                    ),
                    itemCount: list.length,
                    itemBuilder: (context, index) => _Cell(
                      key: ValueKey(list.ids[index]),
                      controller: widget.controller,
                      stars: widget.stars,
                      onTap: () => widget.onTap(index),
                      onLongPress: () => widget.onLongPress(index),
                      showsStars: widget.showsStars,
                      hasActiveStars: widget.hasActiveStars,
                      onStar: () => widget.onStar(list[index].id),
                      onStarLongPress: () => widget.onStarLongPress(list[index].id),
                      photos: widget.photos,
                      entry: list[index],
                      side: grid.cell,
                      description: list[index].kind == PhotoKind.video
                          ? texts.videoNumber(index + 1, list.length)
                          : texts.photoNumber(index + 1, list.length),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.showsStars,
    required this.hasActiveStars,
    required this.controller,
    required this.stars,
    required this.onTap,
    required this.onLongPress,
    required this.onStar,
    required this.onStarLongPress,
    required this.photos,
    required this.entry,
    required this.side,
    required this.description,
    super.key,
  });

  final GalleryController controller;
  final PhotoStars stars;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onStar;
  final bool hasActiveStars;
  final VoidCallback onStarLongPress;
  final bool showsStars;
  final PhotoRepository photos;
  final PhotoEntry entry;
  final double side;
  final String description;

  @override
  Widget build(BuildContext context) {
    final isSelecting = controller.isSelecting;
    final isSelected = controller.isSelected(entry.id);
    final isSmall = side < 72;
    final expires = controller.expiryOf(entry.id);
    final time = expires == null ? null : AppLocalizations.of(context).daysLeft(daysLeft(expires, DateTime.now()));
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          label: time == null ? description : '$description, $time',
          image: true,
          button: true,
          selected: isSelecting || controller.isPicking ? isSelected : null,
          onTap: onTap,
          onLongPress: onLongPress,
          child: GestureDetector(
            onTap: onTap,
            onLongPress: onLongPress,
            excludeFromSemantics: true,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PhotoHero(
                    scope: controller,
                    photos: photos,
                    id: entry.id,
                    modified: entry.modified,
                    child: PhotoPreview(photos: photos, entry: entry, side: side),
                  ),
                  if (entry.kind == PhotoKind.video)
                    PositionedDirectional(top: 6, end: 6, child: VideoBadge(duration: isSmall ? null : entry.duration)),
                  if (time != null) PositionedDirectional(start: 4, bottom: 4, child: _TimeLeft(time)),
                  if (isSelected) _SelectedMark(isSmall: isSmall),
                ],
              ),
            ),
          ),
        ),
        // Nothing is changed on a deleted photo.
        if (showsStars && !controller.source.isRecycleBin)
          PositionedDirectional(
            start: 0,
            bottom: 0,
            child: _Star(
              stars: stars,
              id: entry.id,
              isSmall: isSmall,
              onTap: isSelecting || !hasActiveStars ? null : onStar,
              onLongPress: isSelecting || !hasActiveStars ? null : onStarLongPress,
            ),
          ),
      ],
    );
  }
}

/// The star in the corner of a photo (6.2). Not active while selecting or pinned (GAL-14); the photo then gets the taps.
class _Star extends StatelessWidget {
  const _Star({
    required this.stars,
    required this.id,
    required this.isSmall,
    required this.onTap,
    required this.onLongPress,
  });

  final PhotoStars stars;
  final PhotoId id;
  final bool isSmall;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: stars,
    builder: (context, _) {
      final marks = stars.of(id);
      final icon = SizedBox.square(
        dimension: isSmall ? 24 : 44,
        child: Center(
          child: StarIcon(
            marks: marks,
            size: isSmall ? 14 : 24,
            color: Colors.white,
            shadows: const [Shadow(color: Color(0x99000000), blurRadius: 3, offset: Offset(0, 1))],
          ),
        ),
      );
      if (onTap == null) return IgnorePointer(child: Opacity(opacity: 0.35, child: icon));
      return Semantics(
        label: StarIcon.describe(marks, AppLocalizations.of(context)),
        button: true,
        toggled: marks.isFavourite,
        onTap: onTap,
        onLongPress: onLongPress,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onTap,
          onLongPress: onLongPress,
          child: icon,
        ),
      );
    },
  );
}

/// How long a deleted photo can be restored (ALB-8).
class _TimeLeft extends StatelessWidget {
  const _TimeLeft(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(4)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white)),
      ),
    ),
  );
}

/// Frame and mark of a selected photo. The same in both themes, as it lies on photos (SEL-1).
const selectionColor = Color(0xFF00C853);

/// Marks a selected photo clearly, on light and on dark photos (SEL-1).
class _SelectedMark extends StatelessWidget {
  const _SelectedMark({required this.isSmall});

  final bool isSmall;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selectionColor.withValues(alpha: 0.2),
        border: Border.all(color: selectionColor, width: isSmall ? 3 : 5),
      ),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: Padding(
          padding: EdgeInsets.all(isSmall ? 3 : 8),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: selectionColor,
              shape: BoxShape.circle,
              // Keeps the mark apart from a photo of the same colour.
              boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 3)],
            ),
            child: Icon(Icons.check, size: isSmall ? 21 : 33, color: Colors.black),
          ),
        ),
      ),
    );
  }
}
