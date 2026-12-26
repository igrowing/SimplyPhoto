import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/photo_preview.dart';

/// Lets a photo grow from its place in a grid to the full screen and back (LOK-2).
///
/// The grid shows it cropped, the viewer whole. As the viewer's child has the shape of the photo, a picture that
/// always covers the space between the two passes smoothly from one to the other.
class PhotoHero extends StatelessWidget {
  /// Creates one end of the flight. Both ends have the same [scope] and photo.
  const PhotoHero({
    required this.scope,
    required this.photos,
    required this.id,
    required this.modified,
    required this.child,
    super.key,
  });

  /// The gallery the photo belongs to, as several may show the same one.
  final Object scope;

  /// Where the preview comes from.
  final PhotoRepository photos;

  /// The photo.
  final PhotoId id;

  /// Modification time of the file.
  final int modified;

  /// The photo at this end.
  final Widget child;

  @override
  Widget build(BuildContext context) => HeroMode(
    enabled: !MediaQuery.disableAnimationsOf(context),
    child: Hero(
      tag: (scope, id.value),
      createRectTween: (begin, end) => RectTween(begin: begin, end: end),
      flightShuttleBuilder: (_, _, _, _, _) => PhotoLayers(photos: photos, id: id, modified: modified),
      child: child,
    ),
  );
}
