import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/access_controller.dart';
import 'package:simplyphoto/app/access_questions.dart';
import 'package:simplyphoto/app/app_photo_commands.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/filter_screens.dart';
import 'package:simplyphoto/app/gallery_screen.dart' show positionSettingsKey;
import 'package:simplyphoto/app/kept_padding.dart';
import 'package:simplyphoto/app/kept_tab.dart';
import 'package:simplyphoto/app/main_screen.dart' show MainTab;
import 'package:simplyphoto/app/opened_album.dart';
import 'package:simplyphoto/app/result_layers.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/app/side_screens.dart';
import 'package:simplyphoto/app/tab_results.dart';
import 'package:simplyphoto/app/tab_trail.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/albums/albums_view.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/map/map_picker_screen.dart' show ChosenPoint;
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/top_line.dart';

/// Lets the user choose photos or a position for another app (6.7).
class PickHome extends StatefulWidget {
  /// Creates the screen on top of [services].
  const PickHome({required this.services, super.key});

  /// The services of the app.
  final AppServices services;

  @override
  State<PickHome> createState() => _PickHomeState();
}

class _PickHomeState extends State<PickHome> {
  static final _log = Logger('PickHome');

  AppRequest? _request;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final AppServices(:requests, :photos) = widget.services;
    try {
      final request = await requests.first();
      if (request is! PickPhotos && request is! PickPosition) return await requests.cancel();
      if (request is PickPhotos) photos.options = photos.options.withTypes(request.mimeTypes);
      if (mounted) setState(() => _request = request);
    } on PlatformException catch (e, s) {
      _log.severe('It is not known what is to be chosen', e, s);
      await requests.cancel();
    }
  }

  @override
  Widget build(BuildContext context) => switch (_request) {
    final request? => _PickScreen(services: widget.services, request: request),
    null => const Scaffold(),
  };
}

class _PickScreen extends StatefulWidget {
  const _PickScreen({required this.services, required this.request});

  final AppServices services;
  final AppRequest request;

  @override
  State<_PickScreen> createState() => _PickScreenState();
}

class _PickScreenState extends State<_PickScreen> with SingleTickerProviderStateMixin {
  static final _log = Logger('PickScreen');

  late final bool _isPosition = widget.request is PickPosition;
  late final List<MainTab> _shown = [if (_isPosition) MainTab.map, MainTab.camera, MainTab.albums];

  /// Choosing has an order of its own, one for photos and one for positions (GAL-32).
  late final String _settingsKey = _isPosition ? positionSettingsKey : 'picking';
  late final _tabs = TabController(length: _shown.length, vsync: this);

  /// The chosen photos, in the order in which they were tapped.
  final _picked = ValueNotifier<List<PhotoId>>(const []);
  late final AccessController _access = AccessController(
    access: widget.services.access,
    settings: widget.services.settings,
    updateLibrary: widget.services.updateLibrary,
  );
  late final GalleryController _camera = _createGallery(const CameraPhotos());
  late final _albums = AlbumsController(
    photos: widget.services.photos,
    settings: widget.services.appSettings,
    isPicking: true,
  );
  late final _results = TabResults<MainTab>(createGallery: (_, source) => _createGallery(source), onGallery: () {});
  late final AppPhotoCommands _commands = AppPhotoCommands(
    services: widget.services,
    askForFiles: () => _access.askForFiles(_explainAllFiles),
    screen: () => context,
    onSettings: _openSettings,
    onAbout: _openAbout,
    onHidden: () async {},
    views: () => _views,
  );
  late final FilterScreens _filters = FilterScreens(
    services: widget.services,
    commands: _commands,
    askForFiles: () => _access.askForFiles(_explainAllFiles),
    onSettings: _openSettings,
    onAbout: _openAbout,
    views: () => _views,
  );
  late final AppPhotoViews _views = AppPhotoViews(
    services: widget.services,
    commands: () => _commands,
    filters: () => _filters,
    activeFilter: PhotoFilter.new,
    onSettings: _openSettings,
    onAbout: _openAbout,
  );
  late final AppLifecycleListener _lifecycle;
  GalleryController? _albumGallery;
  final _shownGallery = ValueNotifier<GalleryController?>(null);
  Future<ChosenPoint?> Function()? _takePoint;

  GalleryController _createGallery(PhotoSource source, [SortOrder? startOrder]) => GalleryController(
    photos: widget.services.photos,
    settings: widget.services.settings,
    source: source,
    startOrder: startOrder,
    settingsKey: _settingsKey,
    picked: _picked,
  );

  MainTab get _tab => _shown[_tabs.index];
  late final _trail = TabTrail(_shown.first);

  String get _searchKey => 'gallery.$_settingsKey.search';

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_access.refresh()));
    _tabs.addListener(() => _trail.visit(_tab));
    unawaited(_camera.load());
    unawaited(_albums.load());
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _results.dispose();
    _tabs.dispose();
    _camera.dispose();
    _albums.dispose();
    _access.dispose();
    _picked.dispose();
    _shownGallery.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    unawaited(_access.refresh());
    // The search is remembered as well (GAL-32).
    final text = await widget.services.settings.read(_searchKey);
    if (!mounted) return;
    if (text != null && text.isNotEmpty) _results.search(MainTab.camera, text);
    await _access.askAtFirstStart(_explainAllFiles);
  }

  Future<bool> _explainAllFiles() async => mounted && await explainAllFiles(context);

  void _openSettings() => openSettings(context, widget.services);

  void _openAbout() => openAbout(context, widget.services);

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Chooses the photo at [index], or takes it back (GAL-33).
  Future<void> _pick(GalleryController gallery, int index) async {
    final list = gallery.photos;
    if (list == null || index >= list.length) return;
    final id = list[index].id;
    if (_picked.value.contains(id)) {
      _picked.value = [
        for (final other in _picked.value)
          if (other != id) other,
      ];
    } else if (widget.request case PickPhotos(isMultiple: true)) {
      _picked.value = [..._picked.value, id];
    } else if (!_isPosition || await _positionOf(id) != null) {
      if (mounted) _picked.value = [id];
    } else if (mounted) {
      _say(AppLocalizations.of(context).noLocation);
    }
  }

  Future<GeoPosition?> _positionOf(PhotoId id) async {
    try {
      final found = await widget.services.photos.positions(ChosenPhotos.of([id]));
      return found.isEmpty ? null : GeoPosition(found.latitudes.first, found.longitudes.first);
    } on Exception catch (e, s) {
      _log.severe('The position of a photo could not be read', e, s);
      return null;
    }
  }

  Future<void> _finish() async {
    final texts = AppLocalizations.of(context);
    final AppServices(:requests, :photos) = widget.services;
    try {
      if (!_isPosition) {
        return await requests.answerPhotos(await photos.addressesOf(_picked.value));
      }
      if (_tab != MainTab.map) {
        final position = await _positionOf(_picked.value.first);
        if (position != null) return await requests.answerPosition(position);
      } else {
        final point = await _takePoint?.call();
        if (point != null) {
          return await requests.answerPosition(GeoPosition(point.latitude, point.longitude, zoom: point.zoom));
        }
        if (mounted) _say(texts.choosePositionHint);
      }
    } on TooManyToShare catch (e) {
      if (mounted) _say(texts.tooManyToShare(e.possible));
    } on Exception catch (e, s) {
      _log.severe('The choice could not be handed over', e, s);
      if (mounted) _say(texts.actionFailed);
    }
  }

  Future<void> _search(MainTab tab) async {
    final order =
        (_results.of(tab).lastOrNull?.gallery ?? (tab == MainTab.albums ? _albumGallery : _camera))?.order ??
        await GalleryController.rememberedOrder(widget.services.settings, _settingsKey);
    if (!mounted) return;
    final searched = _results.searchOf(tab);
    final text = tab == MainTab.albums && _albums.opened == null
        ? await _views.searchAlbums(context, _albums, photosFor: searched, order: order, isPicking: true)
        : await _views.search(context, initial: searched, order: order, isPicking: true);
    if (text == null || !mounted) return;
    _results.search(tab, text);
    _followOrder(tab);
    await widget.services.settings.write(_searchKey, text.trim());
  }

  /// The order may have been changed in a result that is closed now (GAL-29).
  void _followOrder(MainTab tab) {
    if (_results.of(tab).isNotEmpty) return;
    unawaited((tab == MainTab.albums ? _albumGallery : _camera)?.reloadSettings() ?? Future<void>.value());
  }

  /// Back closes the top-most thing first, and gives up at the end (NAV-2).
  void _leave() {
    final tab = _tab;
    if (_results.close(tab)) {
      _followOrder(tab);
      unawaited(widget.services.settings.write(_searchKey, ''));
      return;
    }
    if (tab == MainTab.albums && (_albums.close() || _albums.endSearch() || _albums.closeSection())) return;
    if (_trail.previous case final previous?) return _tabs.animateTo(_shown.indexOf(previous));
    unawaited(widget.services.requests.cancel());
  }

  void _setAlbumGallery(GalleryController? gallery) {
    _albumGallery = gallery;
    // It comes and goes while the screen is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shownGallery.value = _albumGallery;
    });
  }

  /// The line above what is open inside the tab, in place of the tabs (GAL-37).
  Widget? _buildHeading(AppLocalizations texts) {
    final (String, HeadedContent)? open = switch (_results.of(_tab).lastOrNull) {
      final result? => (result.title(texts), result.gallery),
      null when _tab != MainTab.albums => null,
      null => switch ((_albums.opened, _shownGallery.value, _albums.title(texts))) {
        (final album?, final gallery?, _) => (albumName(album, texts), gallery),
        (null, _, final title?) => (title, _albums),
        _ => null,
      },
    };
    return open == null ? null : HeadingLine(name: open.$1, content: open.$2, onBack: _leave);
  }

  Widget _buildGallery(MainTab tab, GalleryController gallery, {required Widget empty}) => _views.buildGallery(
    context,
    gallery,
    onPicked: (index) => unawaited(_pick(gallery, index)),
    onSearch: () => unawaited(_search(tab)),
    onFilter: () {},
    empty: empty,
  );

  Widget _buildEmpty(Widget Function() other) => ListenableBuilder(
    listenable: _access,
    builder: (context, _) => _access.level == AccessLevel.none
        ? NoAccessView(onAsk: () => unawaited(_access.ask(_explainAllFiles)))
        : other(),
  );

  Widget _buildTab(MainTab tab, AppLocalizations texts) => switch (tab) {
    MainTab.map => ListenableBuilder(
      listenable: _tabs,
      builder: (context, _) => _views.buildPointPicker(
        start: switch (widget.request) {
          PickPosition(:final start) => start,
          _ => null,
        },
        onReady: (take) => _takePoint = take,
        isShown: _tab == MainTab.map,
      ),
    ),
    MainTab.camera => _buildGallery(
      tab,
      _camera,
      empty: _buildEmpty(
        () => MessageView(
          icon: Icons.photo_camera_outlined,
          text: texts.noCameraPhotos,
          action: texts.showAlbums,
          onAction: () => _tabs.animateTo(_shown.indexOf(MainTab.albums)),
        ),
      ),
    ),
    MainTab.albums => AlbumsView(
      controller: _albums,
      photos: widget.services.photos,
      commands: _commands,
      askForFiles: () => _access.askForFiles(_explainAllFiles),
      onHidden: () {},
      // Albums cannot be selected here, so nothing asks for it.
      onSlideshow: (_, _) async {},
      onSearch: () => unawaited(_search(tab)),
      onSettings: _openSettings,
      onAbout: _openAbout,
      // The chosen photos are kept from album to album (GAL-33).
      canSwipe: () => true,
      openedBuilder: (context, album, {required isCurrent, required onHide}) => OpenedAlbum(
        key: ValueKey((album.id.key, album.saved?.filter, album.saved?.order)),
        album: album,
        isCurrent: isCurrent,
        createGallery: _createGallery,
        onShown: _setAlbumGallery,
        onGone: (gallery) {
          if (gallery == _albumGallery) _setAlbumGallery(null);
        },
        builder: (context, gallery, empty) => _buildGallery(tab, gallery, empty: empty),
      ),
      empty: _buildEmpty(() => MessageView(icon: Icons.photo_outlined, text: texts.nothingToShow)),
    ),
  };

  Widget _buildResult(MainTab tab, TabResult result, AppLocalizations texts) => _buildGallery(
    tab,
    result.gallery,
    empty: MessageView(
      icon: Icons.search_off,
      text: texts.nothingFound(result.filter.words),
      action: texts.changeSearch,
      onAction: () => unawaited(_search(tab)),
    ),
  );

  Widget _buildTopLine(AppLocalizations texts) => ListenableBuilder(
    listenable: Listenable.merge([_picked, _tabs]),
    builder: (context, _) {
      final count = _picked.value.length;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            TextButton(onPressed: () => unawaited(widget.services.requests.cancel()), child: Text(texts.cancel)),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  switch (widget.request) {
                    PickPhotos(isMultiple: true) when count > 0 => texts.selectedCount(count),
                    PickPhotos(isMultiple: true) => texts.choosePhotos,
                    PickPhotos() => texts.choosePhoto,
                    _ => texts.choosePosition,
                  },
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            FilledButton(
              onPressed: _tab == MainTab.map || count > 0 ? () => unawaited(_finish()) : null,
              child: Text(texts.ok),
            ),
          ],
        ),
      );
    },
  );

  Widget _buildTabs(AppLocalizations texts) => TabBar(
    controller: _tabs,
    isScrollable: true,
    tabAlignment: TabAlignment.start,
    tabs: [
      for (final tab in _shown)
        Tab(
          text: switch (tab) {
            MainTab.camera => texts.tabCamera,
            MainTab.albums => texts.tabAlbums,
            MainTab.map => texts.tabMap,
          },
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: KeptPadding(
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            bottom: false,
            child: ListenableBuilder(
              listenable: Listenable.merge([_tabs, _results, _albums, _shownGallery]),
              builder: (context, _) {
                final heading = _buildHeading(texts);
                return Column(
                  children: [
                    _buildTopLine(texts),
                    heading ?? _buildTabs(texts),
                    Expanded(
                      child: TabBarView(
                        controller: _tabs,
                        // A swipe on the map moves the map (TAB-2). Without the tabs to be seen the tab stays.
                        physics: _tab == MainTab.map || heading != null ? const NeverScrollableScrollPhysics() : null,
                        children: [
                          for (final tab in _shown)
                            KeptTab(
                              key: ValueKey(tab),
                              child: ListenableBuilder(
                                listenable: _results,
                                builder: (context, content) => ResultLayers(
                                  results: _results.of(tab),
                                  builder: (result) => _buildResult(tab, result, texts),
                                  child: content ?? const SizedBox.shrink(),
                                ),
                                child: _buildTab(tab, texts),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
