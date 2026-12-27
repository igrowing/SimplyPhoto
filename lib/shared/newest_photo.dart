import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/photo_preview.dart';

/// A small preview of the newest photo of [source]. Takes no space if there is none.
class NewestPhoto extends StatefulWidget {
  /// Creates the preview. Another source needs another key.
  const NewestPhoto({required this.photos, required this.source, this.side = 64, super.key});

  /// The library.
  final PhotoRepository photos;

  /// Which photos.
  final PhotoSource source;

  /// Width and height.
  final double side;

  @override
  State<NewestPhoto> createState() => _NewestPhotoState();
}

class _NewestPhotoState extends State<NewestPhoto> {
  static final _log = Logger('NewestPhoto');

  PhotoEntry? _entry;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final list = await widget.photos.photos(widget.source, SortOrder.initial);
      if (mounted && !list.isEmpty) setState(() => _entry = list[0]);
    } on Exception catch (e, s) {
      _log.warning('A preview could not be read', e, s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    if (entry == null) return const SizedBox.shrink();
    return SizedBox.square(
      dimension: widget.side,
      child: PhotoPreview(photos: widget.photos, entry: entry, side: widget.side),
    );
  }
}
