import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/access_controller.dart';
import 'package:simplyphoto/app/app_photo_commands.dart';
import 'package:simplyphoto/app/kept_padding.dart';
import 'package:simplyphoto/app/main_screen.dart';
import 'package:simplyphoto/app/opened_album.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/app/task_bar.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/albums/albums_view.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/gallery_view.dart';
import 'package:simplyphoto/features/settings/settings_screen.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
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
    settingsKey: 'camera',
  );
  late final _albums = AlbumsController(photos: widget.services.photos, settings: widget.services.appSettings);
  late final AppLifecycleListener _lifecycle;
  late final _commands = AppPhotoCommands(
    services: widget.services,
    askForFiles: () => _access.askForFiles(_explainAllFiles),
    screen: () => context,
    onSettings: _openSettings,
  );
  final _selections = ValueNotifier<Map<MainTab, Selection>>(const {});

  /// The gallery of the album that is open now.
  GalleryController? _albumGallery;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_access.refresh()));
    _camera.addListener(_followSelections);
    unawaited(_camera.load());
    unawaited(_albums.load());
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  void _setAlbumGallery(GalleryController? gallery) {
    _albumGallery = gallery;
    gallery?.addListener(_followSelections);
    _followSelections();
  }

  void _followSelections() {
    final next = {
      for (final (tab, gallery) in [(MainTab.camera, _camera), (MainTab.albums, _albumGallery)])
        if (gallery != null && gallery.isSelecting)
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
  bool _leave(MainTab tab) => switch (tab) {
    MainTab.camera => _camera.clearSelection(),
    MainTab.albums => (_albumGallery?.clearSelection() ?? false) || _albums.close(),
    MainTab.map => false,
  };

  Future<void> _start() async {
    if (widget.services.wasRebuilt) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).libraryRebuilt)));
    }
    // The first photos do not wait for the end of the update.
    unawaited(_access.refresh());
    await _access.askAtFirstStart(_explainAllFiles);
  }

  Future<bool> _explainAllFiles() async {
    if (!mounted) return false;
    final texts = AppLocalizations.of(context);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(texts.allFilesTitle),
        content: SingleChildScrollView(child: Text(texts.allFilesText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.notNow)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.openSettings)),
        ],
      ),
    );
    return agreed ?? false;
  }

  void _openViewer(GalleryController gallery, int index, {required bool isSlideshow}) {
    final list = gallery.photos;
    if (list == null || index >= list.length) return;
    final services = widget.services;
    unawaited(
      Navigator.of(context).push(
        viewerRoute(
          (context) => ViewerScreen(
            photos: services.photos,
            store: services.settings,
            settings: services.appSettings,
            stars: services.stars,
            commands: _commands,
            actions: services.actions,
            openVideo: services.openVideo,
            source: gallery.source,
            order: gallery.order,
            list: list,
            index: index,
            heroScope: gallery,
            isSlideshow: isSlideshow,
            onShown: gallery.showPhoto,
            onSettings: _openSettings,
          ),
        ),
      ),
    );
  }

  /// The screen saver does not show what the user hid (VIE-29).
  Future<void> _checkScreenSaver() async {
    final AppServices(:actions, :photos) = widget.services;
    try {
      final photo = await actions.screenSaverPhoto();
      if (photo != null && !await photos.isShown(photo)) await actions.clearScreenSaver();
    } on PlatformException catch (e, s) {
      _log.severe('The photo of the screen saver could not be checked', e, s);
    }
  }

  void _openSettings() => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsScreen(settings: widget.services.appSettings, photos: widget.services.photos),
      ),
    ),
  );

  @override
  void dispose() {
    _lifecycle.dispose();
    _camera.dispose();
    _albums.dispose();
    _access.dispose();
    _selections.dispose();
    super.dispose();
  }

  Widget _buildNoAccess(AppLocalizations texts) => MessageView(
    icon: Icons.lock_outline,
    text: texts.noAccess,
    action: texts.allowAccess,
    onAction: () => unawaited(_access.ask(_explainAllFiles)),
  );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return KeptPadding(
      child: TaskBar(
        tasks: widget.services.tasks,
        child: MainScreen(
          selections: _selections,
          onLeave: _leave,
          builder: (context, tab, showTab) => switch (tab) {
            MainTab.camera => GalleryView(
              controller: _camera,
              photos: widget.services.photos,
              settings: widget.services.appSettings,
              stars: widget.services.stars,
              commands: _commands,
              onOpen: (index) => _openViewer(_camera, index, isSlideshow: false),
              onSlideshow: (index) => _openViewer(_camera, index, isSlideshow: true),
              onSettings: _openSettings,
              empty: ListenableBuilder(
                listenable: _access,
                builder: (context, _) => switch (_access.level) {
                  AccessLevel.none => _buildNoAccess(texts),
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
              askForFiles: () => _access.askForFiles(_explainAllFiles),
              onHidden: () => unawaited(_checkScreenSaver()),
              onSettings: _openSettings,
              openedBuilder: (context, album) => OpenedAlbum(
                key: ValueKey(album.id.key),
                album: album,
                services: widget.services,
                commands: _commands,
                onGallery: _setAlbumGallery,
                onOpen: _openViewer,
                onSettings: _openSettings,
              ),
              empty: ListenableBuilder(
                listenable: _access,
                builder: (context, _) => _access.level == AccessLevel.none
                    ? _buildNoAccess(texts)
                    : MessageView(icon: Icons.photo_outlined, text: texts.nothingToShow),
              ),
            ),
            MainTab.map => MessageView(icon: Icons.photo_outlined, text: texts.nothingToShow),
          },
        ),
      ),
    );
  }
}
