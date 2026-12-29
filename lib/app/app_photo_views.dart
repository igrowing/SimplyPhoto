import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/filter_screens.dart';
import 'package:simplyphoto/app/gallery_screen.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/gallery_view.dart';
import 'package:simplyphoto/features/map/map_picker_screen.dart';
import 'package:simplyphoto/features/map/map_view.dart';
import 'package:simplyphoto/features/search/search_screen.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_views.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// [PhotoViews] of the app: puts the gallery, the map and the viewer together with the services.
class AppPhotoViews implements PhotoViews {
  /// Creates it.
  AppPhotoViews({
    required this.services,
    required this._commands,
    required this._filters,
    required this.activeFilter,
    required this.onSettings,
    required this.onAbout,
  });

  static final _log = Logger('AppPhotoViews');

  /// The services of the app.
  final AppServices services;

  /// Made later than this, as they need each other.
  final PhotoCommands Function() _commands;
  final FilterScreens Function() _filters;

  /// The filter of the tab the user is in, an empty one if there is none (FOL-15).
  final PhotoFilter Function() activeFilter;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  /// The filter screen.
  FilterScreens get filters => _filters();

  static Future<T?> _push<T>(
    BuildContext context,
    Widget Function(BuildContext context) builder, {
    RouteSettings? settings,
  }) => Navigator.of(context).push(MaterialPageRoute<T>(builder: builder, settings: settings));

  static void _say(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// A gallery with the services of the app.
  Widget buildGallery(
    BuildContext context,
    GalleryController gallery, {
    required VoidCallback onSearch,
    required VoidCallback onFilter,
    required Widget empty,
    ValueChanged<int>? onPicked,
    bool isAlbum = false,
    VoidCallback? onHideAlbum,
  }) => GalleryView(
    controller: gallery,
    photos: services.photos,
    settings: services.appSettings,
    stars: services.stars,
    commands: _commands(),
    isPicking: onPicked != null,
    isAlbum: isAlbum,
    onHideAlbum: onHideAlbum,
    onOpen: onPicked ?? (index) => openGalleryPhoto(context, gallery, index, isSlideshow: false),
    onSlideshow: (index) => openGalleryPhoto(context, gallery, index, isSlideshow: true),
    onSearch: onSearch,
    onMap: () => unawaited(open(context, PhotoScreen.map, gallery.source, title: '')),
    onFilter: onFilter,
    onSettings: onSettings,
    onAbout: onAbout,
    empty: empty,
  );

  /// Opens the photo at [index] of [gallery] in the viewer.
  void openGalleryPhoto(BuildContext context, GalleryController gallery, int index, {required bool isSlideshow}) {
    final list = gallery.photos;
    if (list == null || index >= list.length) return;
    unawaited(
      openViewer(
        context,
        list,
        index,
        source: gallery.source,
        order: gallery.order,
        scope: gallery,
        isSlideshow: isSlideshow,
        onShown: gallery.showPhoto,
      ),
    );
  }

  /// Opens the photo at [index] of [list] in the viewer. Completes when that is closed.
  Future<void> openViewer(
    BuildContext context,
    PhotoList list,
    int index, {
    required PhotoSource source,
    required SortOrder order,
    required Object scope,
    bool isSlideshow = false,
    ValueChanged<PhotoId>? onShown,
  }) => Navigator.of(
    context,
  ).push(viewerOf(list, index, source: source, order: order, scope: scope, isSlideshow: isSlideshow, onShown: onShown));

  /// The way into the viewer with the photo at [index] of [list].
  PageRoute<void> viewerOf(
    PhotoList list,
    int index, {
    required PhotoSource source,
    required SortOrder order,
    required Object scope,
    bool isSlideshow = false,
    ValueChanged<PhotoId>? onShown,
  }) => viewerRoute(
    (context) => ViewerScreen(
      photos: services.photos,
      store: services.settings,
      settings: services.appSettings,
      stars: services.stars,
      commands: _commands(),
      actions: services.actions,
      openVideo: services.openVideo,
      addresses: services.addresses,
      source: source,
      order: order,
      list: list,
      index: index,
      heroScope: scope,
      isSlideshow: isSlideshow,
      onShown: onShown ?? (_) {},
      onSettings: onSettings,
      onAbout: onAbout,
    ),
  );

  /// Opens the search for photos. Returns the text to search for, `null` if the user went back. While [isPicking] no
  /// photo opens.
  Future<String?> search(
    BuildContext context, {
    required String initial,
    required SortOrder order,
    bool isPicking = false,
  }) async => switch (await _openSearch(context, initial: initial, order: order, isPicking: isPicking)) {
    PhotosSearched(:final text) => text,
    _ => null,
  };

  /// Opens the search from the tiles of [albums], where it can also find albums (SEA-20). [photosFor] is the text of
  /// the active search for photos. What concerns albums is done here. Returns the text to search photos for.
  Future<String?> searchAlbums(
    BuildContext context,
    AlbumsController albums, {
    required String photosFor,
    required SortOrder order,
    bool isPicking = false,
  }) async {
    final texts = AppLocalizations.of(context);
    String nameOf(Album album) => albumName(album, texts);
    final isActive = albums.words.isNotEmpty && photosFor.isEmpty;
    final answer = await _openSearch(
      context,
      initial: isActive ? albums.words : photosFor,
      order: order,
      isPicking: isPicking,
      albums: AlbumSearch(
        isActive: isActive,
        find: (text) => [...?albums.board?.all.where((album) => isAlbumFound(nameOf(album), text))],
        build: (context, found, onTap) => FoundAlbums(albums: found, photos: services.photos, onTap: onTap),
      ),
    );
    switch (answer) {
      case null:
        return null;
      case PhotosSearched(:final text):
        albums.clearSelection();
        return text;
      case AlbumsSearched(:final text):
        albums.search(text, nameOf: nameOf);
        // Photos found before would lie above the albums.
        return '';
      case AlbumFound(:final album):
        albums
          ..endSearch()
          ..open(album);
        return '';
    }
  }

  Future<SearchAnswer?> _openSearch(
    BuildContext context, {
    required String initial,
    required SortOrder order,
    required bool isPicking,
    AlbumSearch? albums,
  }) => _push<SearchAnswer>(
    context,
    (screen) => SearchScreen(
      photos: services.photos,
      words: services.words,
      histories: services.histories,
      order: order,
      initial: initial,
      albums: albums,
      onOpen: isPicking
          ? null
          : (list, index, {required source, required order, required scope}) =>
                unawaited(openViewer(context, list, index, source: source, order: order, scope: scope)),
    ),
  );

  /// The photo map (17.2). [onBack] leaves it.
  Widget buildMap(PhotoSource source, {bool isShown = true, VoidCallback? onBack}) => MapView(
    photos: services.photos,
    places: services.places,
    location: services.location,
    surface: services.map,
    actions: services.actions,
    views: this,
    source: source,
    isShown: isShown,
    onBack: onBack,
  );

  @override
  Future<void> open(
    BuildContext context,
    PhotoScreen view,
    PhotoSource source, {
    required String title,
    SortOrder? order,
  }) async {
    switch (view) {
      case PhotoScreen.gallery:
        await _push<void>(
          context,
          (context) => GalleryScreen(views: this, source: source, title: title, startOrder: order),
          settings: staysWhilePinned,
        );
      case PhotoScreen.map:
        await _push<void>(
          context,
          // It has no app bar either (GAL-35), and the keyboard does not move the map.
          (context) => Scaffold(
            resizeToAvoidBottomInset: false,
            body: SafeArea(
              bottom: false,
              child: buildMap(source, onBack: () => unawaited(Navigator.of(context).maybePop())),
            ),
          ),
        );
      case PhotoScreen.viewer:
        await openFirst(context, source, order: order ?? SortOrder.initial);
    }
  }

  /// Opens the first photo of [source] in the viewer, or says that there is none.
  Future<void> openFirst(
    BuildContext context,
    PhotoSource source, {
    required SortOrder order,
    bool isSlideshow = false,
  }) async {
    final PhotoList list;
    try {
      list = await services.photos.photos(source, order);
    } on Exception catch (e, s) {
      _log.severe('The photos could not be read', e, s);
      if (context.mounted) _say(context, AppLocalizations.of(context).photosFailed);
      return;
    }
    if (!context.mounted) return;
    if (list.isEmpty) return _say(context, AppLocalizations.of(context).nothingToShow);
    await openViewer(context, list, 0, source: source, order: order, scope: Object(), isSlideshow: isSlideshow);
  }

  @override
  Future<void> choose(BuildContext context, PhotoFilter filter, {required String title, SortOrder? order}) async {
    final photos = services.photos;
    final texts = AppLocalizations.of(context);
    final active = activeFilter();
    final all = FilteredPhotos(filter);
    ChosenPhotos? within;
    final choices = <(PhotoSource, int count, int onMap)>[];
    try {
      final ids = (await photos.photos(all, SortOrder.initial)).ids;
      choices.add((all, ids.length, (await photos.positions(all)).length));
      if (!active.isEmpty) {
        final fitting = (await photos.photos(FilteredPhotos(active), SortOrder.initial)).ids.toSet();
        final both = [
          for (final id in ids)
            if (fitting.contains(id)) PhotoId(id),
        ];
        // Only if it makes a difference (FOL-15).
        if (both.isNotEmpty && both.length != ids.length) {
          within = ChosenPhotos.of(both);
          choices.add((within, both.length, (await photos.positions(within)).length));
        }
      }
    } on Exception catch (e, s) {
      _log.severe('The photos could not be counted', e, s);
      if (context.mounted) _say(context, texts.photosFailed);
      return;
    }
    if (!context.mounted) return;
    final chosen = await showMenuSheet<(PhotoSource, PhotoScreen)>(
      context,
      title: title,
      children: [
        for (final (source, count, onMap) in choices) ...[
          if (source == within)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
              child: Text(texts.withinFilter, style: Theme.of(context).textTheme.titleSmall),
            ),
          for (final (view, icon, name, number) in [
            (PhotoScreen.gallery, Icons.grid_view, texts.viewGallery, count),
            (PhotoScreen.map, Icons.map_outlined, texts.tabMap, onMap),
            (PhotoScreen.viewer, Icons.fullscreen, texts.viewViewer, count),
          ])
            Builder(
              builder: (context) => ListTile(
                leading: Icon(icon),
                title: Text(name),
                trailing: Text('$number'),
                enabled: number > 0,
                onTap: () => Navigator.pop(context, (source, view)),
              ),
            ),
        ],
      ],
    );
    if (chosen == null || !context.mounted) return;
    await open(context, chosen.$2, chosen.$1, title: title, order: order);
  }

  /// The filter of the map picker is its own, and has no "Show in map".
  Future<PhotoFilter?> _editMapFilter(BuildContext context, PhotoFilter filter) =>
      filters.edit(context, filter, order: () async => SortOrder.initial, hasMap: false);

  /// Lets the user choose a position on the map (EDT-8).
  Future<(double, double)?> pickPosition(
    BuildContext context, {
    required (double, double)? position,
    required List<PhotoId> edited,
  }) async {
    final chosen = await _push<Object?>(
      context,
      (context) => MapPickerScreen.point(
        photos: services.photos,
        places: services.places,
        location: services.location,
        surface: services.map,
        actions: services.actions,
        views: this,
        store: services.mapMemory,
        editFilter: _editMapFilter,
        position: position,
        edited: edited,
      ),
    );
    return chosen is ChosenPoint ? (chosen.latitude, chosen.longitude) : null;
  }

  /// Shows a position on the map, such as that of a link of another app (MAP-27).
  Future<void> showPosition(BuildContext context, (double, double) position, {double? zoom, String? name}) =>
      _push<void>(
        context,
        (context) => MapPickerScreen.view(
          photos: services.photos,
          places: services.places,
          location: services.location,
          surface: services.map,
          actions: services.actions,
          views: this,
          store: services.mapMemory,
          editFilter: _editMapFilter,
          position: position,
          zoom: zoom,
          name: name,
        ),
      );

  /// The map on which a point is chosen, as a part of a screen for another app (GAL-34).
  Widget buildPointPicker({
    required GeoPosition? start,
    required ValueChanged<Future<ChosenPoint?> Function()> onReady,
    required bool isShown,
  }) => MapPickerScreen.point(
    photos: services.photos,
    places: services.places,
    location: services.location,
    surface: services.map,
    actions: services.actions,
    views: this,
    store: services.mapMemory,
    editFilter: _editMapFilter,
    position: start == null ? null : (start.latitude, start.longitude),
    zoom: start?.zoom,
    onReady: onReady,
    isShown: isShown,
  );

  /// Lets the user choose an area on the map (14.1).
  Future<PhotoArea?> pickArea(BuildContext context, PhotoArea area) async {
    final chosen = await _push<Object?>(
      context,
      (context) => MapPickerScreen.area(
        photos: services.photos,
        places: services.places,
        location: services.location,
        surface: services.map,
        actions: services.actions,
        views: this,
        store: services.mapMemory,
        editFilter: _editMapFilter,
        area: area,
      ),
    );
    return chosen is PhotoArea ? chosen : null;
  }

  /// Lets the user take the position of a photo (EDT-8).
  Future<(double, double)?> pickPositionOfPhoto(BuildContext context) async {
    final photo = await _push<PhotoId>(
      context,
      (screen) => GalleryScreen(
        views: this,
        source: const FilteredPhotos(withPosition),
        title: AppLocalizations.of(context).choosePhoto,
        isPicking: true,
      ),
    );
    if (photo == null) return null;
    final found = await services.photos.positions(ChosenPhotos.of([photo]));
    return found.isEmpty ? null : (found.latitudes.first, found.longitudes.first);
  }
}

/// Fits every photo with a position.
const withPosition = PhotoFilter(area: PhotoArea(south: -90, north: 90));
