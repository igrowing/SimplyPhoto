import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/fast_scroller.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/photo_grid.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/star_icon.dart';

/// A gallery: the grid of photos with its toolbar (6). It has no app bar and no choice of folders (GAL-35, GAL-36).
class GalleryView extends StatefulWidget {
  /// Creates the gallery of [controller].
  const GalleryView({
    required this.controller,
    required this.photos,
    required this.settings,
    required this.stars,
    required this.commands,
    required this.empty,
    required this.onOpen,
    required this.onSlideshow,
    required this.onSearch,
    required this.onFilter,
    required this.onSettings,
    required this.onAbout,
    this.heading,
    this.onBack,
    this.isPicking = false,
    super.key,
  });

  /// State of the gallery.
  final GalleryController controller;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Space between the photos, and what happens after a command.
  final AppSettings settings;

  /// The star of each photo.
  final PhotoStars stars;

  /// What can be done with photos.
  final PhotoCommands commands;

  /// Called with the number of the photo to open.
  final ValueChanged<int> onOpen;

  /// Called with the number of the photo a slideshow starts with.
  final ValueChanged<int> onSlideshow;

  /// Opens the search.
  final VoidCallback onSearch;

  /// Opens the filter.
  final VoidCallback onFilter;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  /// Shown if there are no photos and none are being read.
  final Widget empty;

  /// Name of what is shown, above the first row (GAL-37). The Camera tab has none.
  final String? heading;

  /// Leaves what is shown, with an arrow before [heading]. `null` if there is no arrow.
  final VoidCallback? onBack;

  /// Whether a photo is chosen here, and nothing else is done with it.
  final bool isPicking;

  @override
  State<GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<GalleryView> {
  final _scroll = ScrollController();
  double _width = 0;
  double _height = 0;
  PhotoId? _shownPhoto;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_showLastViewed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!PinnedScope.of(context) || !widget.controller.isSelecting) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.clearSelection();
    });
  }

  bool get _isPinned => PinnedScope.read(context)?.value ?? false;

  @override
  void dispose() {
    widget.controller.removeListener(_showLastViewed);
    _scroll.dispose();
    super.dispose();
  }

  /// Moves to the photo seen in the viewer, if it is out of view (GAL-9).
  void _showLastViewed() {
    final id = widget.controller.lastViewed;
    final list = widget.controller.photos;
    if (id == null || id == _shownPhoto || list == null || !_scroll.hasClients) return;
    _shownPhoto = id;
    final index = list.ids.indexOf(id.value);
    if (index < 0) return;
    final grid = _grid(context);
    final top = grid.topOf(index);
    final room = _height - photoToolbarHeight - MediaQuery.paddingOf(context).bottom;
    if (top >= _scroll.offset && top + grid.cell <= _scroll.offset + room) return;
    _scroll.jumpTo((top - (room - grid.cell) / 2).clamp(0, _scroll.position.maxScrollExtent));
  }

  void _startSlideshow() {
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    widget.onSlideshow(_grid(context).indexAt(x: 0, y: offset, count: widget.controller.photos?.length ?? 0));
  }

  GridGeometry _grid(BuildContext context) => GridGeometry(
    width: _width,
    columns: columnsFor(width: _width, cellWidth: widget.controller.cellWidth),
    gap: widget.settings.photoGap / MediaQuery.devicePixelRatioOf(context),
    top: widget.heading == null ? 0 : _headingHeight(context),
  );

  double _headingHeight(BuildContext context) {
    final text = MediaQuery.textScalerOf(context).scale(Theme.of(context).textTheme.titleLarge?.fontSize ?? 22) * 1.4;
    return math.max(24 + text, widget.onBack == null ? 0 : kMinInteractiveDimension);
  }

  Widget? _buildHeading(BuildContext context, int count) {
    final heading = widget.heading;
    if (heading == null) return null;
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(count);
    final onBack = widget.onBack;
    return Container(
      height: _headingHeight(context),
      padding: EdgeInsetsDirectional.only(start: onBack == null ? 16 : 4, end: 16),
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              tooltip: AppLocalizations.of(context).back,
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
            ),
          Expanded(
            child: Semantics(
              header: true,
              child: _HeadingText(
                name: heading,
                number: number,
                style: Theme.of(context).textTheme.titleLarge ?? const TextStyle(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<String> _labelAt(double offset) async {
    final texts = AppLocalizations.of(context);
    final total = widget.controller.photos?.length ?? 0;
    final index = _grid(context).indexAt(x: 0, y: offset, count: total);
    final field = widget.controller.order.field;
    // No position is to be seen while pinned (PIN-2).
    if (widget.controller.source.isRecycleBin || (_isPinned && field == SortField.place)) {
      return texts.positionOf(index + 1, total);
    }
    return switch (await widget.controller.sortValueAt(index)) {
      DayValue(:final day) => formatDay(day),
      NameValue(:final name) => name,
      PlaceValue(name: final name?) => name,
      PlaceValue(:final latitude, :final longitude) =>
        '${latitude.toStringAsFixed(2)}, ${longitude.toStringAsFixed(2)}',
      RatingValue(:final stars) => '★' * stars + '☆' * (5 - stars),
      WidthValue(:final pixels) => texts.pixels(pixels),
      SizeValue(:final bytes) => formatFileSize(bytes),
      null => field == SortField.place ? texts.noLocation : texts.positionOf(index + 1, total),
    };
  }

  static String _name(SortField field, AppLocalizations texts) => switch (field) {
    SortField.date => texts.sortDate,
    SortField.name => texts.sortName,
    SortField.place => texts.sortPlace,
    SortField.rating => texts.sortRating,
    SortField.modified => texts.sortModified,
    SortField.width => texts.sortWidth,
    SortField.size => texts.sortSize,
  };

  Future<void> _chooseOrder() async {
    final texts = AppLocalizations.of(context);
    final order = widget.controller.order;
    final chosen = await showMenuSheet<SortField>(
      context,
      title: texts.sortBy,
      route: staysWhilePinned,
      children: [
        for (final field in SortField.values)
          ListTile(
            title: Text(_name(field, texts)),
            selected: field == order.field,
            trailing: field == order.field ? Icon(order.descending ? Icons.arrow_downward : Icons.arrow_upward) : null,
            onTap: () => Navigator.pop(context, field),
          ),
      ],
    );
    if (chosen == null) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await widget.controller.chooseOrder(chosen);
  }

  /// Runs a command on the selected photos and then ends the selection, if the user wants that (SEL-8).
  ///
  /// What removes photos from here [endsAlways].
  Future<void> _onSelection(
    Future<bool> Function(BuildContext context, List<PhotoId> ids) command, {
    bool endsAlways = false,
  }) async {
    final isDone = await command(context, widget.controller.selectedPhotos);
    if (isDone && mounted && (endsAlways || widget.settings.deselectsAfterAction)) widget.controller.clearSelection();
  }

  ToolbarButton _selectionButton(
    IconData icon,
    String label,
    Future<bool> Function(BuildContext context, List<PhotoId> ids) command, {
    bool endsAlways = false,
  }) => ToolbarButton(
    icon: icon,
    label: label,
    onPressed: () => unawaited(_onSelection(command, endsAlways: endsAlways)),
  );

  /// The recycle bin has these commands only (ALB-8).
  List<ToolbarButton> _buildBinButtons(AppLocalizations texts) {
    final commands = widget.commands;
    if (widget.controller.isSelecting) {
      return [
        _selectionButton(Icons.restore_from_trash_outlined, texts.restore, commands.restore, endsAlways: true),
        _selectionButton(Icons.delete_forever_outlined, texts.deleteForGood, commands.erase, endsAlways: true),
      ];
    }
    return [
      ToolbarButton(
        icon: Icons.delete_sweep_outlined,
        label: texts.emptyRecycleBin,
        onPressed: () => unawaited(
          commands.erase(context, [for (final id in widget.controller.photos?.ids ?? const <int>[]) PhotoId(id)]),
        ),
      ),
    ];
  }

  void _onTap(int index) {
    if (widget.controller.isSelecting) return widget.controller.toggleSelected(index);
    widget.onOpen(index);
  }

  void _onLongPress(int index) {
    if (_isPinned) return;
    if (widget.isPicking) return widget.onOpen(index);
    final photo = widget.controller.photos?[index];
    // A selected photo can still be looked at (SEL-4).
    if (photo != null && widget.controller.isSelected(photo.id)) return widget.onOpen(index);
    unawaited(HapticFeedback.selectionClick());
    widget.controller.selectUpTo(index);
  }

  Future<void> _openMenu() async {
    final texts = AppLocalizations.of(context);
    final commands = widget.commands;
    Widget item(IconData icon, String title, VoidCallback action) => Builder(
      builder: (context) =>
          ListTile(leading: Icon(icon), title: Text(title), onTap: () => Navigator.pop(context, action)),
    );

    final open = await showMenuSheet<VoidCallback>(
      context,
      children: [
        if (!widget.controller.isSelecting) item(Icons.filter_alt_outlined, texts.filter, widget.onFilter),
        item(Icons.select_all, texts.selectAll, widget.controller.selectAll),
        if (widget.controller.isSelecting) ...[
          item(
            Icons.location_on_outlined,
            texts.showInMap,
            () => unawaited(commands.showInMap(context, widget.controller.selectedPhotos)),
          ),
          item(Icons.sell_outlined, texts.setTags, () => unawaited(_onSelection(commands.setTags))),
          item(Icons.edit_note, texts.editProperties, () => unawaited(_onSelection(commands.editProperties))),
        ] else
          item(Icons.grid_view, texts.columns, () => unawaited(_chooseColumns())),
        item(Icons.settings_outlined, texts.settings, widget.onSettings),
        item(Icons.help_outline, texts.about, widget.onAbout),
      ],
    );
    if (open != null && mounted) open();
  }

  List<ToolbarButton> _buildButtons(AppLocalizations texts) {
    final isPinned = PinnedScope.of(context);
    final more = ToolbarButton(
      icon: Icons.more_vert,
      label: texts.more,
      onPressed: () => unawaited(isPinned ? showPinnedMenu(context, onAbout: widget.onAbout) : _openMenu()),
    );
    if (widget.controller.source.isRecycleBin) return isPinned ? [more] : _buildBinButtons(texts);
    final order = widget.controller.order;
    if (widget.controller.isSelecting && !isPinned) {
      final marks = widget.stars.ofAll(widget.controller.selectedPhotos);
      return [
        _selectionButton(Icons.share_outlined, texts.share, widget.commands.share),
        _selectionButton(Icons.copy_outlined, texts.copyTo, widget.commands.copy),
        _selectionButton(Icons.drive_file_move_outlined, texts.moveTo, widget.commands.move, endsAlways: true),
        _selectionButton(Icons.delete_outline, texts.delete, widget.commands.delete, endsAlways: true),
        ToolbarButton(
          picture: StarIcon(marks: marks),
          label: texts.favTags,
          description: StarIcon.describe(marks, texts),
          onPressed: () => unawaited(_onSelection(widget.commands.toggleFavourite)),
          onLongPress: () => unawaited(_onSelection(widget.commands.setTags)),
        ),
        more,
      ];
    }
    final name = _name(order.field, texts);
    return [
      if (!widget.isPicking) ToolbarButton(icon: Icons.play_arrow, label: texts.slideshow, onPressed: _startSlideshow),
      if (!isPinned) ToolbarButton(icon: Icons.search, label: texts.search, onPressed: widget.onSearch),
      ToolbarButton(
        icon: order.descending ? Icons.south : Icons.north,
        label: name,
        description: order.descending ? texts.sortedDescending(name) : texts.sortedAscending(name),
        onPressed: () => unawaited(_chooseOrder()),
      ),
      if (!widget.isPicking) more,
    ];
  }

  Future<void> _chooseColumns() => showMenuSheet<void>(
    context,
    title: AppLocalizations.of(context).columns,
    children: [
      ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final grid = _grid(context);
          return Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 24, 8),
            child: Row(
              children: [
                Expanded(
                  child: Slider(
                    value: grid.columns.toDouble(),
                    min: minColumns.toDouble(),
                    max: maxColumns.toDouble(),
                    divisions: maxColumns - minColumns,
                    label: '${grid.columns}',
                    semanticFormatterCallback: (value) => '${value.round()}',
                    onChanged: (value) => unawaited(
                      widget.controller.setCellWidth(
                        GridGeometry(width: grid.width, columns: value.round(), gap: grid.gap).cell,
                      ),
                    ),
                  ),
                ),
                Text('${grid.columns}', style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
          );
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.settings]),
    builder: (context, _) {
      final texts = AppLocalizations.of(context);
      final list = widget.controller.photos;
      if (widget.controller.hasFailed && list == null) {
        return MessageView(icon: Icons.error_outline, text: texts.photosFailed);
      }
      if (list == null) return const SizedBox.shrink();
      if (list.isEmpty) {
        if (widget.controller.isReading && widget.heading == null) return const _Reading();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?_buildHeading(context, 0),
            Expanded(child: widget.empty),
          ],
        );
      }
      final bottom = photoToolbarHeight + MediaQuery.paddingOf(context).bottom;
      return LayoutBuilder(
        builder: (context, box) {
          _width = box.maxWidth;
          _height = box.maxHeight;
          return Stack(
            children: [
              Positioned.fill(
                child: FastScroller(
                  scroll: _scroll,
                  labelAt: _labelAt,
                  bottomPadding: bottom,
                  child: PhotoGrid(
                    controller: widget.controller,
                    photos: widget.photos,
                    list: list,
                    scroll: _scroll,
                    bottomPadding: bottom,
                    gap: _grid(context).gap,
                    headingHeight: _grid(context).top,
                    heading: _buildHeading(context, list.length),
                    stars: widget.stars,
                    onTap: _onTap,
                    onLongPress: _onLongPress,
                    showsStars: !widget.isPicking,
                    hasActiveStars: !PinnedScope.of(context),
                    onStar: (id) => unawaited(widget.commands.toggleFavourite(context, [id])),
                    onStarLongPress: (id) => unawaited(widget.commands.setTags(context, [id])),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListenableBuilder(
                  listenable: widget.stars,
                  builder: (context, _) => PhotoToolbar(buttons: _buildButtons(texts)),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Name and number of what is shown. A long name is shortened, the number never.
class _HeadingText extends StatelessWidget {
  const _HeadingText({required this.name, required this.number, required this.style});

  final String name;
  final String number;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final whole = AppLocalizations.of(context).albumHeading(name, number);
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: whole, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final isLong = painter.didExceedMaxLines;
        painter.dispose();
        if (!isLong) return Text(whole, style: style, maxLines: 1);
        return Row(
          children: [
            Flexible(
              child: Text(name, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Text(' ($number)', style: style, maxLines: 1),
          ],
        );
      },
    );
  }
}

/// Shown on first start until the first photos are known (STA-2).
class _Reading extends StatelessWidget {
  const _Reading();

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(AppLocalizations.of(context).readingPhotos, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}
