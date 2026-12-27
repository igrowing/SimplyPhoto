import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/kept_padding.dart';
import 'package:simplyphoto/app/result_layers.dart';
import 'package:simplyphoto/app/selection_line.dart';
import 'package:simplyphoto/app/tab_results.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/filter_text.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// Order and size of the cells while a photo is chosen for its position (GAL-32).
const positionSettingsKey = 'pickingPosition';

/// A gallery on top of another screen (NAV-3).
class GalleryScreen extends StatefulWidget {
  /// Shows the photos of [source] below the heading [title]. If it [isPicking], a tap returns the [PhotoId].
  const GalleryScreen({
    required this.views,
    required this.source,
    required this.title,
    this.startOrder,
    this.isPicking = false,
    super.key,
  });

  /// Opens what belongs to a gallery.
  final AppPhotoViews views;

  /// Which photos.
  final PhotoSource source;

  /// Name of what is shown.
  final String title;

  /// The order it opens in, `null` for the remembered one.
  final SortOrder? startOrder;

  /// Whether a photo is chosen.
  final bool isPicking;

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  /// There is only one place for results here.
  static const _here = 0;

  late final GalleryController _gallery = _createGallery(widget.source, widget.startOrder);
  late final _results = TabResults<int>(createGallery: (_, source) => _createGallery(source), onGallery: _refresh);

  /// Picking a position has an order of its own (GAL-32).
  GalleryController _createGallery(PhotoSource source, [SortOrder? startOrder]) => GalleryController(
    photos: widget.views.services.photos,
    settings: widget.views.services.settings,
    source: source,
    startOrder: startOrder,
    settingsKey: widget.isPicking ? positionSettingsKey : 'shown',
  );

  GalleryController get _top => _results.of(_here).lastOrNull?.gallery ?? _gallery;

  @override
  void initState() {
    super.initState();
    _gallery.addListener(_refresh);
    _results.addListener(_refresh);
    unawaited(_gallery.load());
  }

  @override
  void dispose() {
    _results.dispose();
    _gallery.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// The order may have been changed above (GAL-29).
  void _followOrder() {
    if (_results.of(_here).isEmpty) unawaited(_gallery.reloadSettings());
  }

  /// Back closes the top-most thing first (NAV-2).
  void _leave() {
    if (_top.clearSelection()) return;
    if (_results.close(_here)) _followOrder();
  }

  Future<void> _search() async {
    final text = await widget.views.search(
      context,
      initial: _results.searchOf(_here),
      order: _top.order,
      isPicking: widget.isPicking,
    );
    if (text == null || !mounted) return;
    // Another photo without a position would be of no use.
    _results.search(_here, text, within: widget.isPicking ? withPosition : const PhotoFilter());
    _followOrder();
  }

  Future<void> _filter() async {
    final filter = await widget.views.filters.edit(context, _results.filterOf(_here), order: () async => _top.order);
    if (filter == null || !mounted) return;
    _results.filter(_here, filter);
    _followOrder();
  }

  Widget _build(BuildContext context, GalleryController gallery, {required String heading, required Widget empty}) =>
      widget.views.buildGallery(
        context,
        gallery,
        heading: heading,
        // Like the system's Back: a search result closes first (NAV-2).
        onBack: () => unawaited(Navigator.of(context).maybePop()),
        onSearch: () => unawaited(_search()),
        onFilter: () => unawaited(_filter()),
        onPicked: widget.isPicking
            ? (index) {
                final list = gallery.photos;
                if (list != null && index < list.length) Navigator.pop(context, list[index].id);
              }
            : null,
        empty: empty,
      );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final top = _top;
    return PopScope<Object?>(
      canPop: !top.isSelecting && _results.of(_here).isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: KeptPadding(
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (top.isSelecting) SelectionLine(count: top.selectedCount, onCancel: top.clearSelection),
                Expanded(
                  child: ResultLayers(
                    results: _results.of(_here),
                    builder: (result) {
                      final conditions = result.isSearch ? result.filter.words : describeFilter(result.filter, texts);
                      return _build(
                        context,
                        result.gallery,
                        heading: result.isSearch ? texts.searchHeading(conditions) : texts.filterHeading(conditions),
                        empty: MessageView(
                          icon: Icons.search_off,
                          text: texts.nothingFound(conditions),
                          action: result.isSearch ? texts.changeSearch : texts.changeFilter,
                          onAction: () => unawaited(result.isSearch ? _search() : _filter()),
                        ),
                      );
                    },
                    child: _build(
                      context,
                      _gallery,
                      heading: widget.title,
                      empty: MessageView(icon: Icons.photo_outlined, text: texts.nothingToShow),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
