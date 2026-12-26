import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/fast_scroller.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/photo_grid.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

/// A gallery: the grid of photos with its toolbar (6). It has no app bar and no choice of folders (GAL-35, GAL-36).
class GalleryView extends StatefulWidget {
  /// Creates the gallery of [controller].
  const GalleryView({
    required this.controller,
    required this.photos,
    required this.settings,
    required this.empty,
    required this.onOpen,
    required this.onSlideshow,
    required this.onSettings,
    this.heading,
    super.key,
  });

  /// State of the gallery.
  final GalleryController controller;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Space between the photos.
  final AppSettings settings;

  /// Called with the number of the photo to open.
  final ValueChanged<int> onOpen;

  /// Called with the number of the photo a slideshow starts with.
  final ValueChanged<int> onSlideshow;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Shown if there are no photos and none are being read.
  final Widget empty;

  /// Name of what is shown, above the first row (GAL-37). The Camera tab has none.
  final String? heading;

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

  static double _headingHeight(BuildContext context) =>
      24 + MediaQuery.textScalerOf(context).scale(Theme.of(context).textTheme.titleLarge?.fontSize ?? 22) * 1.4;

  Widget? _buildHeading(BuildContext context, int count) {
    final heading = widget.heading;
    if (heading == null) return null;
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(count);
    return Semantics(
      header: true,
      child: Container(
        height: _headingHeight(context),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          AppLocalizations.of(context).albumHeading(heading, number),
          style: Theme.of(context).textTheme.titleLarge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  Future<String> _labelAt(double offset) async {
    final texts = AppLocalizations.of(context);
    final total = widget.controller.photos?.length ?? 0;
    final index = _grid(context).indexAt(x: 0, y: offset, count: total);
    final field = widget.controller.order.field;
    return switch (await widget.controller.sortValueAt(index)) {
      DayValue(:final day) => formatDay(day),
      NameValue(:final name) => name,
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

  Future<void> _openMenu() async {
    final texts = AppLocalizations.of(context);
    final open = await showMenuSheet<VoidCallback>(
      context,
      children: [
        ListTile(
          leading: const Icon(Icons.grid_view),
          title: Text(texts.columns),
          onTap: () => Navigator.pop(context, () => unawaited(_chooseColumns())),
        ),
        ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: Text(texts.settings),
          onTap: () => Navigator.pop(context, widget.onSettings),
        ),
      ],
    );
    if (open != null && mounted) open();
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
      final order = widget.controller.order;
      final name = _name(order.field, texts);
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
                    onOpen: widget.onOpen,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: PhotoToolbar(
                  buttons: [
                    ToolbarButton(icon: Icons.play_arrow, label: texts.slideshow, onPressed: _startSlideshow),
                    ToolbarButton(
                      icon: order.descending ? Icons.south : Icons.north,
                      label: name,
                      description: order.descending ? texts.sortedDescending(name) : texts.sortedAscending(name),
                      onPressed: () => unawaited(_chooseOrder()),
                    ),
                    ToolbarButton(icon: Icons.more_vert, label: texts.more, onPressed: () => unawaited(_openMenu())),
                  ],
                ),
              ),
            ],
          );
        },
      );
    },
  );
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
