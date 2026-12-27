import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/newest_photo.dart';

/// The newest photo of the chosen folder or album (FOL-4). Takes no space if there is none.
class FolderPreview extends StatelessWidget {
  /// Creates the preview for the photos that fit [filter].
  const FolderPreview({required this.photos, required this.filter, super.key});

  /// The library.
  final PhotoRepository photos;

  /// Which photos, `null` if nothing is chosen.
  final PhotoFilter? filter;

  @override
  Widget build(BuildContext context) => switch (filter) {
    null => const SizedBox.shrink(),
    final filter => Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: NewestPhoto(key: ValueKey(filter), photos: photos, source: FilteredPhotos(filter)),
    ),
  };
}
