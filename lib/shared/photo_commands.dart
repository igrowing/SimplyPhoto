import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/copy_or_move.dart';

/// What the user can do with one or several photos, in a gallery and in the viewer (3.6).
///
/// Each command tells the user about failures itself, through [context]. It returns `false` if it was given up before
/// anything was done.
abstract interface class PhotoCommands {
  /// Whether the outcome of a command is on the screen, perhaps with "Undo". Nothing else may take its place.
  bool get isTelling;

  /// Hands the photos to another app.
  Future<bool> share(BuildContext context, List<PhotoId> ids);

  /// Makes all photos favourites, or none if all are already (TAB-12).
  Future<bool> toggleFavourite(BuildContext context, List<PhotoId> ids);

  /// Opens the tag picker (12.3).
  Future<bool> setTags(BuildContext context, List<PhotoId> ids);

  /// Opens the properties editor (15.1).
  Future<bool> editProperties(BuildContext context, List<PhotoId> ids);

  /// Shows the photos on a map (3.6).
  Future<void> showInMap(BuildContext context, List<PhotoId> ids);

  /// Asks for a folder and copies the photos into it (19.1).
  Future<bool> copy(BuildContext context, List<PhotoId> ids);

  /// Asks for a folder and moves the photos into it (19.1).
  Future<bool> move(BuildContext context, List<PhotoId> ids);

  /// Asks for a folder and copies or moves the folders of [albums] into it, with everything below them (OPS-25).
  Future<bool> transferAlbums(BuildContext context, List<Album> albums, FolderTransfer kind);

  /// Takes the photos out of the album of [person], with a message that can undo it (PEO-11).
  Future<bool> removeFromPerson(BuildContext context, int person, List<PhotoId> ids);

  /// Shows the face of [person] in the photo [id] on the tile of their album (PEO-24).
  Future<bool> useAsMainFace(BuildContext context, int person, PhotoId id);

  /// Asks for a new name of one photo (VIE-15).
  Future<bool> rename(BuildContext context, PhotoId id);

  /// Moves the photos to the recycle bin, with a message that can undo it (OPS-8). With [album] that goes too.
  Future<bool> delete(BuildContext context, List<PhotoId> ids, {AlbumRemoval? album});

  /// Puts photos in the recycle bin back to where they were (OPS-19).
  Future<bool> restore(BuildContext context, List<PhotoId> ids);

  /// Deletes photos in the recycle bin for good, after a question (OPS-20).
  Future<bool> erase(BuildContext context, List<PhotoId> ids);
}

/// An album that is deleted together with its photos.
class AlbumRemoval {
  /// Creates it.
  const AlbumRemoval({required this.remove, required this.undo});

  /// Removes the album. Called after its photos are gone.
  final Future<void> Function() remove;

  /// Brings the album back. Called after its photos are back.
  final Future<void> Function() undo;
}
