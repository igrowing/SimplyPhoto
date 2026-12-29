import 'package:photo_core/src/albums.dart';
import 'package:photo_core/src/folder_rules.dart';
import 'package:photo_core/src/places/fold_text.dart';

/// What the user can do with selected albums (`COL-12`).
enum AlbumCommand {
  /// Copy the folder with its photos into another one (`OPS-25`).
  copy,

  /// Move the folder into another one (`OPS-25`).
  move,

  /// Hide it in this app (`COL-13`).
  hide,

  /// Hide the folder from all apps (`COL-23`).
  hideFromAll,

  /// Give it another name.
  rename,

  /// Choose the picture of a person (`PEO-24`).
  chooseFace,

  /// Make one album of several of the same person (`PEO-20`).
  merge,

  /// Say that the faces of a person do not belong together (`PEO-22`).
  scatter,

  /// Delete it.
  delete,

  /// Move it to "Frequently used" or back (`COL-10`).
  setFrequent,

  /// Show its photos one after another (9.4).
  slideshow,

  /// Show its photos on the map (`MAP-6`).
  showInMap,
}

/// The commands that work for each of [albums] (`COL-14`). The others are inactive. None without an album.
Set<AlbumCommand> commandsFor(Iterable<AlbumId> albums) {
  if (albums.isEmpty) return const {};
  final common = albums.map(_commandsOf).reduce((all, some) => all.intersection(some));
  return common.difference(
    albums.length == 1 ? const {AlbumCommand.merge} : const {AlbumCommand.rename, AlbumCommand.chooseFace},
  );
}

Set<AlbumCommand> _commandsOf(AlbumId id) => switch (id) {
  // Deleted photos are on no map and in no slideshow (`OPS-9`).
  FixedAlbumId(album: FixedAlbum.recycleBin) => {},
  FixedAlbumId() => {AlbumCommand.slideshow, AlbumCommand.showInMap},
  MessengerAlbumId() => {AlbumCommand.hide, AlbumCommand.setFrequent, AlbumCommand.slideshow, AlbumCommand.showInMap},
  // The name of a person is no file (`PEO-9`).
  PersonAlbumId() => {
    AlbumCommand.hide,
    AlbumCommand.rename,
    AlbumCommand.chooseFace,
    AlbumCommand.merge,
    AlbumCommand.scatter,
    AlbumCommand.slideshow,
    AlbumCommand.showInMap,
  },
  SavedAlbumId() => {
    AlbumCommand.rename,
    AlbumCommand.delete,
    AlbumCommand.setFrequent,
    AlbumCommand.slideshow,
    AlbumCommand.showInMap,
  },
  FolderAlbumId(:final folder) => {
    if (folder.path.isNotEmpty) AlbumCommand.copy,
    if (canRenameFolder(folder)) ...[AlbumCommand.move, AlbumCommand.rename],
    AlbumCommand.hide,
    if (canHideFromAllApps(folder)) AlbumCommand.hideFromAll,
    AlbumCommand.delete,
    AlbumCommand.setFrequent,
    AlbumCommand.slideshow,
    AlbumCommand.showInMap,
  },
};

/// Whether an album called [name] is found by [text]: every word of it is in the name, in any case and without accents
/// (`SEA-20`). An empty text finds every album.
bool isAlbumFound(String name, String text) {
  final folded = foldText(name);
  return foldText(text).split(' ').every(folded.contains);
}
