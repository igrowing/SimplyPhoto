import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';

/// What the user can do with one or several photos, in a gallery and in the viewer (3.6).
///
/// Each command tells the user about failures itself, through [context]. It returns `false` if it was given up before
/// anything was done.
abstract interface class PhotoCommands {
  /// Hands the photos to another app.
  Future<bool> share(BuildContext context, List<PhotoId> ids);

  /// Makes all photos favourites, or none if all are already (TAB-12).
  Future<bool> toggleFavourite(BuildContext context, List<PhotoId> ids);

  /// Opens the tag picker (12.3).
  Future<bool> setTags(BuildContext context, List<PhotoId> ids);

  /// Opens the properties editor (15.1).
  Future<bool> editProperties(BuildContext context, List<PhotoId> ids);
}
