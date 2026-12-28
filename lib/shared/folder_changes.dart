import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// Changes of folders and saved albums, which the choices of the user about albums follow (13.2).
class FolderChanges {
  /// Creates it.
  const FolderChanges({required this._photos, required this._settings});

  final PhotoRepository _photos;
  final AppSettings _settings;

  /// Gives [folder] another name or path. Throws a [FolderException].
  Future<PhotoFolder> rename(PhotoFolder folder, String text) async =>
      _follow(folder, await _photos.renameFolder(folder, text));

  /// Moves [folder] with everything in it into [parent] on the same volume (OPS-25). Throws a [FolderException].
  Future<PhotoFolder> moveInto(PhotoFolder parent, PhotoFolder folder) async =>
      _follow(folder, await _photos.moveFolderInto(parent, folder));

  Future<PhotoFolder> _follow(PhotoFolder folder, PhotoFolder renamed) async {
    await (
      _settings.setLibrary(_settings.library.renamed(folder, renamed)),
      _settings.setAlbums(_settings.albums.renamed(folder, renamed)),
    ).wait;
    return renamed;
  }

  /// Gives a saved album another name. Throws a [FolderException].
  Future<void> renameSaved(SavedAlbumId id, String name) async {
    final renamed = await _photos.renameSavedAlbum(id, name);
    await _settings.setAlbums(_settings.albums.savedMoved(id, renamed));
  }

  /// Deletes a saved album, not its photos (ALB-10). Throws a [FolderException].
  Future<void> deleteSaved(SavedAlbumId id) async {
    await _photos.deleteSavedAlbum(id);
    await _settings.setAlbums(_settings.albums.savedMoved(id, null));
  }

  /// How the saved [album] is deleted together with its photos, and brought back.
  AlbumRemoval removalOfSaved(SavedAlbum album) {
    final (:folder, :name) = album.id.place;
    final isFrequent = _settings.albums.frequent.contains(album.id.key);
    return AlbumRemoval(
      remove: () => deleteSaved(album.id),
      undo: () async {
        final id = await _photos.saveAlbum(folder, name, album.filter, album.order);
        if (isFrequent) await _settings.setAlbums(_settings.albums.withFrequent(id, isFrequent: true));
      },
    );
  }

  /// Hides [folder] from all apps (COL-23). Its count is kept for the list of hidden albums.
  /// Throws a [FolderException].
  Future<void> hideFromAll(PhotoFolder folder) async {
    // Remembered first: a folder that is hidden but in no list could not be shown again.
    await _settings.setAlbums(_settings.albums.withHiddenFromAll(folder, isHidden: true));
    try {
      await _photos.setHiddenFromAllApps(folder, isHidden: true);
    } on FolderException {
      await _settings.setAlbums(_settings.albums.withHiddenFromAll(folder, isHidden: false));
      rethrow;
    }
  }

  /// Shows [folder] again, in this app and in the others, whoever hid it (FOL-7). Throws a [FolderException].
  Future<void> showAgain(PhotoFolder folder) async {
    await _photos.setHiddenFromAllApps(folder, isHidden: false);
    await _settings.setAlbums(_settings.albums.withHiddenFromAll(folder, isHidden: false));
    await showInApp(FolderAlbumId(folder));
    if (messengerOf(folder.path) case final messenger?) await showInApp(MessengerAlbumId(messenger));
  }

  /// Shows an album again that was hidden in this app only (COL-13).
  Future<void> showInApp(AlbumId id) => _settings.setLibrary(_settings.library.withHidden(id, isHidden: false));
}
