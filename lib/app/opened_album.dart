import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/features/gallery/gallery_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// The photos of an album inside the Albums tab (COL-11).
class OpenedAlbum extends StatefulWidget {
  /// Shows [album]. Another album needs another key.
  const OpenedAlbum({
    required this.album,
    required this.services,
    required this.onOpen,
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
    source: AlbumPhotos(widget.album.id),
    // All albums share their order and size of the cells.
    settingsKey: 'albums',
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
      onSettings: widget.onSettings,
      empty: MessageView(icon: Icons.photo_album_outlined, text: texts.emptyAlbum),
    );
  }
}
