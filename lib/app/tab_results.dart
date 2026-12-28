import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/filter_text.dart';

/// Photos found by a search or a filter, shown as a gallery above the content of a tab (GAL-37).
class TabResult {
  const TabResult._({required this.gallery, required this.filter, required this.isSearch});

  /// Its photos.
  final GalleryController gallery;

  /// What was asked for.
  final PhotoFilter filter;

  /// Whether it is a search. Otherwise it is a filter.
  final bool isSearch;

  /// What was asked for, in words.
  String conditions(AppLocalizations texts) => isSearch ? filter.words : describeFilter(filter, texts);

  /// Its name in the line above it (GAL-37).
  String title(AppLocalizations texts) =>
      isSearch ? texts.searchHeading(conditions(texts)) : texts.filterHeading(conditions(texts));
}

/// The search and the filter that are active in each `Tab`, or in another place with a gallery. A search lies above the filter (GAL-30, GAL-31).
class TabResults<Tab extends Object> extends ChangeNotifier {
  /// Creates the state without results.
  TabResults({required this._createGallery, required this._onGallery});

  final GalleryController Function(Tab tab, PhotoSource source) _createGallery;

  /// Called whenever a selected photo may have changed.
  final VoidCallback _onGallery;

  final _results = <Tab, List<TabResult>>{};

  /// The results in [tab], the one on top last.
  List<TabResult> of(Tab tab) => _results[tab] ?? const [];

  /// The filter that is active in [tab], an empty one if there is none (FIL-11).
  PhotoFilter filterOf(Tab tab) => _find(tab, isSearch: false)?.filter ?? const PhotoFilter();

  /// The text of the search that is active in [tab], empty if there is none (SEA-4).
  String searchOf(Tab tab) => _find(tab, isSearch: true)?.filter.words ?? '';

  TabResult? _find(Tab tab, {required bool isSearch}) =>
      of(tab).where((result) => result.isSearch == isSearch).firstOrNull;

  /// Shows the photos with all words of [text]. An empty text ends the search (SEA-17). Only the area of [within]
  /// applies too.
  void search(Tab tab, String text, {PhotoFilter within = const PhotoFilter()}) {
    final words = text.trim();
    _show(tab, words.isEmpty ? const PhotoFilter() : PhotoFilter(words: words, area: within.area), isSearch: true);
  }

  /// Shows the photos that fit [filter]. A new filter ends the search, an empty one the filter.
  void filter(Tab tab, PhotoFilter filter) => _show(tab, filter, isSearch: false);

  void _show(Tab tab, PhotoFilter filter, {required bool isSearch}) {
    if (_find(tab, isSearch: isSearch)?.filter == filter && of(tab).lastOrNull?.isSearch == isSearch) return;
    final kept = [
      for (final result in of(tab))
        // Below a new filter there is nothing, and an ended one leaves the search as it is.
        if (result.isSearch != isSearch && (isSearch || filter.isEmpty)) result,
    ];
    final added = filter.isEmpty
        ? null
        : TabResult._(gallery: _createGallery(tab, FilteredPhotos(filter)), filter: filter, isSearch: isSearch);
    added?.gallery.addListener(_onGallery);
    _replace(tab, [...kept, ?added]);
    if (added != null) unawaited(added.gallery.load());
  }

  /// Ends the result on top. Returns whether there was one.
  bool close(Tab tab) {
    final results = of(tab);
    if (results.isEmpty) return false;
    _replace(tab, results.sublist(0, results.length - 1));
    // The order may have been changed above it (GAL-29).
    if (of(tab).lastOrNull case final result?) unawaited(result.gallery.reloadSettings());
    return true;
  }

  void _replace(Tab tab, List<TabResult> results) {
    final gone = of(tab).where((result) => !results.contains(result)).toList();
    _results[tab] = results;
    notifyListeners();
    _onGallery();
    if (gone.isEmpty) return;
    // Its widget goes with the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final result in gone) {
        result.gallery.dispose();
      }
    });
  }

  @override
  void dispose() {
    for (final result in _results.values.expand((results) => results)) {
      result.gallery.dispose();
    }
    super.dispose();
  }
}
