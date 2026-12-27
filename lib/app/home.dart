import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/access_controller.dart';
import 'package:simplyphoto/app/access_questions.dart';
import 'package:simplyphoto/app/app_photo_commands.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/app_requests.dart';
import 'package:simplyphoto/app/filter_screens.dart';
import 'package:simplyphoto/app/kept_padding.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/app/opened_album.dart';
import 'package:simplyphoto/app/pinned_commands.dart';
import 'package:simplyphoto/app/result_layers.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/app/side_screens.dart';
import 'package:simplyphoto/app/tab_results.dart';
import 'package:simplyphoto/app/task_bar.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/albums/albums_view.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/settings/problem_reports_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/filter_text.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// Puts the features into the main screen and follows the life of the app.
class Home extends StatefulWidget {
  /// Creates the main screen on top of [services].
  const Home({required this.services, super.key});

  /// The services of the app.
  final AppServices services;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  static final _log = Logger('Home');

  late final AccessController _access = AccessController(
    access: widget.services.access,
    settings: widget.services.settings,
    updateLibrary: widget.services.updateLibrary,
  );
  late final GalleryController _camera = GalleryController(
    photos: widget.services.photos,
    settings: widget.services.settings,
    source: const CameraPhotos(),
    settingsKey: _settingsKeyOf(MainTab.camera),
  );
  late final _albums = AlbumsController(photos: widget.services.photos, settings: widget.services.appSettings);
  late final AppLifecycleListener _lifecycle;
  late final AppPhotoCommands _commands = AppPhotoCommands(
    services: widget.services,
    askForFiles: () => _access.askForFiles(_explainAllFiles),
    screen: () => context,
    onSettings: _openSettings,
    onAbout: _openAbout,
    onHidden: _checkScreenSaver,
    views: () => _views,
  );
  late final _guardedCommands = PinnedCommands(_commands, widget.services.pinned);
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
    commands: () => _guardedCommands,
    filters: () => _filters,
    activeFilter: () => _results.filterOf(_tab.value ?? MainTab.camera),
    onSettings: _openSettings,
    onAbout: _openAbout,
  );

  late final _requests = AppRequests(
    services: widget.services,
    views: _views,
    commands: _guardedCommands,
    screen: () => context,
  );

  /// The tab that is at rest.
  final _tab = ValueNotifier<MainTab?>(MainTab.camera);
  late final _results = TabResults<MainTab>(
    createGallery: (tab, source) => GalleryController(
      photos: widget.services.photos,
      settings: widget.services.settings,
      source: source,
      settingsKey: _settingsKeyOf(tab),
    ),
    onGallery: _followSelections,
  );

  /// Numbers behind the names of the tabs (TAB-9).
  final _counts = ValueNotifier<Map<MainTab, int>>(const {});
  final _tabsWithResult = ValueNotifier<Set<MainTab>>(const {});
  final _selections = ValueNotifier<Map<MainTab, Selection>>(const {});

  /// A result has the order and cell size of the tab it is shown in (GAL-29).
  static String _settingsKeyOf(MainTab tab) => tab == MainTab.camera ? 'camera' : albumsSettingsKey;

  /// The gallery of the album that is open now.
  GalleryController? _albumGallery;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume, onHide: widget.services.tagger.hide);
    _camera
      ..addListener(_followSelections)
      ..addListener(_count);
    _albums.addListener(_count);
    _results.addListener(
      () => _tabsWithResult.value = {
        for (final tab in MainTab.values)
          if (_results.of(tab).isNotEmpty) tab,
      },
    );
    unawaited(_camera.load());
    unawaited(_albums.load());
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  void _count() {
    final next = {
      if (_camera.photos case final photos?) MainTab.camera: photos.length,
      if (_albums.board case final board?) MainTab.albums: board.frequent.length + board.other.length,
    };
    if (!mapEquals(next, _counts.value)) _counts.value = next;
  }

  /// Looks for changes, and then for photos whose time in the recycle bin is over (OPS-18).
  Future<void> _refresh() async {
    await _access.refresh();
    try {
      await widget.services.photos.cleanRecycleBin();
    } on Exception catch (e, s) {
      _log.severe('The recycle bin could not be cleaned', e, s);
    }
    await widget.services.tagger.show();
  }

  void _resume() {
    unawaited(_refresh());
    // Another app may have changed album files, which the system does not tell (ALB-5).
    unawaited(_albums.refresh());
  }

  void _setAlbumGallery(GalleryController? gallery) {
    _albumGallery = gallery;
    gallery?.addListener(_followSelections);
    _followSelections();
  }

  /// The gallery at the bottom of [tab].
  GalleryController? _baseGallery(MainTab tab) => switch (tab) {
    MainTab.camera => _camera,
    MainTab.albums => _albumGallery,
    MainTab.map => null,
  };

  /// The gallery the user sees in [tab].
  GalleryController? _topGallery(MainTab tab) => _results.of(tab).lastOrNull?.gallery ?? _baseGallery(tab);

  void _followSelections() {
    final next = {
      for (final tab in MainTab.values)
        if (_topGallery(tab) case final gallery? when gallery.isSelecting)
          tab: Selection(count: gallery.selectedCount, onCancel: gallery.clearSelection),
    };
    final isSame =
        next.length == _selections.value.length &&
        next.entries.every((entry) => _selections.value[entry.key]?.count == entry.value.count);
    if (isSame) return;
    // An album may close while the screen is being built.
    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _followSelections();
      });
      return;
    }
    _selections.value = next;
  }

  /// Back and a tap on the name of the tab close the top-most thing first (NAV-2).
  bool _leave(MainTab tab) {
    if (_topGallery(tab)?.clearSelection() ?? false) return true;
    if (_results.close(tab)) {
      _followOrder(tab);
      return true;
    }
    return tab == MainTab.albums && _albums.close();
  }

  /// The order may have been changed in a result that is closed now (GAL-29).
  void _followOrder(MainTab tab) {
    if (_results.of(tab).isEmpty) unawaited(_baseGallery(tab)?.reloadSettings() ?? Future<void>.value());
  }

  Future<SortOrder> _orderOf(MainTab tab) async =>
      _topGallery(tab)?.order ?? await GalleryController.rememberedOrder(widget.services.settings, _settingsKeyOf(tab));

  Future<void> _search(MainTab tab) async {
    final order = await _orderOf(tab);
    if (!mounted) return;
    final text = await _views.search(context, initial: _results.searchOf(tab), order: order);
    if (text == null || !mounted) return;
    _results.search(tab, text);
    _followOrder(tab);
  }

  Future<void> _filter(MainTab tab) async {
    final filter = await _filters.edit(context, _results.filterOf(tab), order: () => _orderOf(tab));
    if (filter == null || !mounted) return;
    _results.filter(tab, filter);
    _followOrder(tab);
  }

  Future<void> _start() async {
    if (widget.services.wasRebuilt) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).libraryRebuilt)));
    }
    // The first photos do not wait for the end of the update.
    unawaited(_refresh());
    // Whoever wants to see one photo is not asked anything. The next start does it.
    if (await _requests.start() || !mounted) return;
    await _access.askAtFirstStart(_explainAllFiles);
    await _offerReport();
  }

  /// Tells once that the app crashed. A report is never sent by itself (STA-7).
  Future<void> _offerReport() async {
    final AppServices(:problems, :pinned, :actions) = widget.services;
    // Whoever the phone was lent to is not asked. The next start does it.
    await problems.load();
    if (pinned.value) return;
    final report = await problems.takeNewCrash();
    if (report == null || !mounted) return;
    final isWanted = await showDialog<bool>(
      context: context,
      builder: (context) {
        final texts = AppLocalizations.of(context);
        return AlertDialog(
          title: Text(texts.appClosed),
          content: SingleChildScrollView(child: Text(texts.appClosedText)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.notNow)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.shareReport)),
          ],
        );
      },
    );
    if (!(isWanted ?? false) || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => ProblemReportScreen(problems: problems, report: report, onShare: actions.shareText),
      ),
    );
  }

  Future<bool> _explainAllFiles() async => mounted && await explainAllFiles(context);

  /// The screen saver does not show what the user hid or deleted (VIE-29).
  Future<void> _checkScreenSaver() async {
    final AppServices(:actions, :photos) = widget.services;
    try {
      final photo = await actions.screenSaverPhoto();
      if (photo != null && !await photos.isShown(photo)) await actions.clearScreenSaver();
    } on PlatformException catch (e, s) {
      _log.severe('The photo of the screen saver could not be checked', e, s);
    }
  }

  void _openSettings() => openSettings(context, widget.services);

  void _openAbout() => openAbout(context, widget.services);

  @override
  void dispose() {
    _lifecycle.dispose();
    _requests.dispose();
    _results.dispose();
    _tabsWithResult.dispose();
    _counts.dispose();
    _tab.dispose();
    _camera.dispose();
    _albums.dispose();
    _access.dispose();
    _selections.dispose();
    super.dispose();
  }

  Widget _buildNoAccess() => NoAccessView(onAsk: () => unawaited(_access.ask(_explainAllFiles)));

  Widget _buildResult(MainTab tab, TabResult result, AppLocalizations texts) {
    final TabResult(:gallery, :filter, :isSearch) = result;
    final conditions = isSearch ? filter.words : describeFilter(filter, texts);
    void change() => unawaited(isSearch ? _search(tab) : _filter(tab));
    return _views.buildGallery(
      context,
      gallery,
      heading: isSearch ? texts.searchHeading(conditions) : texts.filterHeading(conditions),
      onSearch: () => unawaited(_search(tab)),
      onFilter: () => unawaited(_filter(tab)),
      empty: MessageView(
        icon: Icons.search_off,
        text: texts.nothingFound(conditions),
        action: isSearch ? texts.changeSearch : texts.changeFilter,
        onAction: change,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return KeptPadding(
      child: TaskBar(
        tasks: widget.services.tasks,
        child: MainScreen(
          selections: _selections,
          counts: _counts,
          results: _tabsWithResult,
          restingTab: _tab,
          onLeave: _leave,
          builder: (context, tab, showTab) => ListenableBuilder(
            listenable: _results,
            builder: (context, content) => ResultLayers(
              results: _results.of(tab),
              builder: (result) => _buildResult(tab, result, texts),
              child: content ?? const SizedBox.shrink(),
            ),
            child: switch (tab) {
              MainTab.camera => _views.buildGallery(
                context,
                _camera,
                onSearch: () => unawaited(_search(tab)),
                onFilter: () => unawaited(_filter(tab)),
                empty: ListenableBuilder(
                  listenable: _access,
                  builder: (context, _) => switch (_access.level) {
                    AccessLevel.none => _buildNoAccess(),
                    _ => MessageView(
                      icon: Icons.photo_camera_outlined,
                      text: texts.noCameraPhotos,
                      action: texts.cameraFolders,
                      onAction: _openSettings,
                      other: texts.showAlbums,
                      onOther: () => showTab(MainTab.albums),
                    ),
                  },
                ),
              ),
              MainTab.albums => AlbumsView(
                controller: _albums,
                photos: widget.services.photos,
                commands: _guardedCommands,
                askForFiles: () => _access.askForFiles(_explainAllFiles),
                onHidden: () => unawaited(_checkScreenSaver()),
                onSearch: () => unawaited(_search(tab)),
                onSettings: _openSettings,
                onAbout: _openAbout,
                openedBuilder: (context, album) => OpenedAlbum(
                  // A saved album may be replaced by another one of the same name.
                  key: ValueKey((album.id.key, album.saved?.filter, album.saved?.order)),
                  album: album,
                  createGallery: (source, startOrder) => GalleryController(
                    photos: widget.services.photos,
                    settings: widget.services.settings,
                    source: source,
                    startOrder: startOrder,
                    settingsKey: albumsSettingsKey,
                  ),
                  onGallery: _setAlbumGallery,
                  builder: (context, gallery, heading, empty) => _views.buildGallery(
                    context,
                    gallery,
                    heading: heading,
                    onBack: () => _leave(tab),
                    onSearch: () => unawaited(_search(tab)),
                    onFilter: () => unawaited(_filter(tab)),
                    empty: empty,
                  ),
                ),
                empty: ListenableBuilder(
                  listenable: _access,
                  builder: (context, _) => _access.level == AccessLevel.none
                      ? _buildNoAccess()
                      : MessageView(icon: Icons.photo_outlined, text: texts.nothingToShow),
                ),
              ),
              MainTab.map => ValueListenableBuilder(
                valueListenable: _tab,
                // Every photo that has a position (COL-16). Nothing is loaded while the tabs move past it (COL-17).
                builder: (context, resting, _) =>
                    _views.buildMap(const FilteredPhotos(PhotoFilter()), isShown: resting == MainTab.map),
              ),
            },
          ),
        ),
      ),
    );
  }
}
