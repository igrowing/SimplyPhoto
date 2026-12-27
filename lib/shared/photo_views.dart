import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';

/// Ways to look at photos (13.5).
enum PhotoScreen {
  /// The grid.
  gallery,

  /// The photo map.
  map,

  /// One photo after the other in full screen.
  viewer,
}

/// Opens photos on top of the current screen.
abstract interface class PhotoViews {
  /// Shows the photos of [source] in [view], in [order] or in the usual one. A gallery has [title] as its heading.
  /// Completes when that screen is closed.
  Future<void> open(
    BuildContext context,
    PhotoScreen view,
    PhotoSource source, {
    required String title,
    SortOrder? order,
  });

  /// "Show in ...": asks for the view, and whether the filter in use applies too, with the number of photos for each
  /// (FOL-14, FOL-15). The photos are those that fit [filter].
  Future<void> choose(BuildContext context, PhotoFilter filter, {required String title, SortOrder? order});
}
