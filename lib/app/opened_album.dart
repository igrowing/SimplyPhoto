import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// All albums share their order and size of the cells.
const albumsSettingsKey = 'albums';

/// The photos of an album inside the Albums tab (COL-11).
class OpenedAlbum extends StatefulWidget {
  /// Shows [album]. Another album needs another key.
  const OpenedAlbum({
    required this.album,
    required this.createGallery,
    required this.onGallery,
    required this.builder,
    super.key,
  });

  /// Which album.
  final Album album;

  /// Creates the state of its gallery. A saved album has an order of its own (TAB-3).
  final GalleryController Function(PhotoSource source, SortOrder? startOrder) createGallery;

  /// Called with the gallery when it is there, and with `null` when it goes.
  final ValueChanged<GalleryController?> onGallery;

  /// Builds the gallery with its heading and what it shows without photos.
  final Widget Function(BuildContext context, GalleryController gallery, String heading, Widget empty) builder;

  @override
  State<OpenedAlbum> createState() => _OpenedAlbumState();
}

class _OpenedAlbumState extends State<OpenedAlbum> {
  late final _gallery = widget.createGallery(switch (widget.album.saved) {
    final saved? => FilteredPhotos(saved.filter),
    null => AlbumPhotos(widget.album.id),
  }, widget.album.saved?.order);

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
    return widget.builder(
      context,
      _gallery,
      albumName(widget.album, texts),
      MessageView(
        icon: Icons.photo_album_outlined,
        text: widget.album.saved == null ? texts.emptyAlbum : texts.emptySavedAlbum,
      ),
    );
  }
}
