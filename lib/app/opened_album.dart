import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/gallery_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// All albums share their order and size of the cells.
const albumsSettingsKey = 'albums';

/// The photos of an album inside the Albums tab (COL-11).
class OpenedAlbum extends StatefulWidget {
  /// Shows [album]. Another album needs another key.
  const OpenedAlbum({
    required this.album,
    required this.services,
    required this.onOpen,
    required this.onSearch,
    required this.onFilter,
    required this.onSettings,
    required this.commands,
    required this.onGallery,
    super.key,
  });

  /// Which album.
  final Album album;

  /// The services of the app.
  final AppServices services;

  /// Opens a photo of the gallery in the viewer.
  final void Function(GalleryController gallery, int index, {required bool isSlideshow}) onOpen;

  /// Opens the search.
  final VoidCallback onSearch;

  /// Opens the filter.
  final VoidCallback onFilter;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// What can be done with photos.
  final PhotoCommands commands;

  /// Called with the gallery when it is there, and with `null` when it goes.
  final ValueChanged<GalleryController?> onGallery;

  @override
  State<OpenedAlbum> createState() => _OpenedAlbumState();
}

class _OpenedAlbumState extends State<OpenedAlbum> {
  late final _gallery = GalleryController(
    photos: widget.services.photos,
    settings: widget.services.settings,
    source: switch (widget.album.saved) {
      final saved? => FilteredPhotos(saved.filter),
      null => AlbumPhotos(widget.album.id),
    },
    // A saved album has an order of its own (TAB-3).
    startOrder: widget.album.saved?.order,
    settingsKey: albumsSettingsKey,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_gallery.load());
    widget.onGallery(_gallery);
  }

  @override
  void dispose() {
    widget.onGallery(null);
    _gallery.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return GalleryView(
      controller: _gallery,
      photos: widget.services.photos,
      settings: widget.services.appSettings,
      stars: widget.services.stars,
      commands: widget.commands,
      heading: albumName(widget.album, texts),
      onOpen: (index) => widget.onOpen(_gallery, index, isSlideshow: false),
      onSlideshow: (index) => widget.onOpen(_gallery, index, isSlideshow: true),
      onSearch: widget.onSearch,
      onFilter: widget.onFilter,
      onSettings: widget.onSettings,
      empty: MessageView(
        icon: Icons.photo_album_outlined,
        text: widget.album.saved == null ? texts.emptyAlbum : texts.emptySavedAlbum,
      ),
    );
  }
}
