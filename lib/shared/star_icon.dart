import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// Colour of a favourite's star, in both themes.
const favouriteColor = Color(0xFFFFC531);

/// The star of a photo in its three looks: filled for a favourite, with a dot for other tags, plain without tags
/// (GAL-11).
class StarIcon extends StatelessWidget {
  /// Creates the star for [marks].
  const StarIcon({required this.marks, this.size, this.color, this.shadows, super.key});

  /// What the photo has.
  final PhotoMarks marks;

  /// Width and height, by default as other icons.
  final double? size;

  /// Colour of the outline, by default as other icons.
  final Color? color;

  /// Shadow that makes it readable on a photo.
  final List<Shadow>? shadows;

  /// Spoken state (NFR-18).
  static String describe(PhotoMarks marks, AppLocalizations texts) => marks.isFavourite
      ? texts.starFavourite
      : marks.hasOtherTags
      ? texts.starTagged
      : texts.starNone;

  @override
  Widget build(BuildContext context) {
    if (marks.isFavourite) return Icon(Icons.star_rounded, size: size, color: favouriteColor, shadows: shadows);
    final outline = Icon(Icons.star_border_rounded, size: size, color: color, shadows: shadows);
    if (!marks.hasOtherTags) return outline;
    final whole = size ?? IconTheme.of(context).size ?? 24;
    return Stack(
      alignment: Alignment.center,
      children: [
        outline,
        Icon(Icons.circle, size: whole * 0.26, color: color, shadows: shadows),
      ],
    );
  }
}
