import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/gallery/gallery_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/person_question.dart';

/// All albums share their order and size of the cells.
const albumsSettingsKey = 'albums';

/// The photos of an album inside the Albums tab (COL-11).
class OpenedAlbum extends StatefulWidget {
  /// Shows [album]. Another album needs another key.
  const OpenedAlbum({
    required this.album,
    required this.createGallery,
    required this.onShown,
    required this.onGone,
    required this.builder,
    required this.isCurrent,
    this.photos,
    super.key,
  });

  /// Which album.
  final Album album;

  /// Whether it is the opened one. Otherwise it is only seen beside that during a swipe (COL-26).
  final bool isCurrent;

  /// Creates the state of its gallery. A saved album has an order of its own (TAB-3).
  final GalleryController Function(PhotoSource source, SortOrder? startOrder) createGallery;

  /// The library, `null` where the user is not asked about persons.
  final PhotoRepository? photos;

  /// Called with the gallery when it is that of the opened album.
  final ValueChanged<GalleryController> onShown;

  /// Called with the gallery when it goes. Another one may be there already.
  final ValueChanged<GalleryController> onGone;

  /// Builds the gallery with what it shows without photos.
  final Widget Function(BuildContext context, GalleryController gallery, Widget empty) builder;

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
    if (widget.isCurrent) widget.onShown(_gallery);
  }

  @override
  void didUpdateWidget(OpenedAlbum old) {
    super.didUpdateWidget(old);
    if (widget.isCurrent && !old.isCurrent) widget.onShown(_gallery);
  }

  @override
  void dispose() {
    widget.onGone(_gallery);
    _gallery.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final gallery = widget.builder(
      context,
      _gallery,
      MessageView(
        icon: Icons.photo_album_outlined,
        text: widget.album.saved == null ? texts.emptyAlbum : texts.emptySavedAlbum,
      ),
    );
    return switch ((widget.album.id, widget.photos)) {
      (PersonAlbumId(:final person), final photos?) => PersonAlbum(photos: photos, person: person, child: gallery),
      _ => gallery,
    };
  }
}
