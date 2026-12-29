import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The name of a built-in album on the screen.
String fixedAlbumName(FixedAlbum album, AppLocalizations texts) => switch (album) {
  FixedAlbum.favourites => texts.favourites,
  FixedAlbum.tagged => texts.tagged,
  FixedAlbum.allPhotos => texts.allPhotos,
  FixedAlbum.allVideos => texts.allVideos,
  FixedAlbum.everything => texts.everything,
  FixedAlbum.recycleBin => texts.recycleBin,
};

/// The name of [album] on the screen.
String albumName(Album album, AppLocalizations texts) => switch (album.id) {
  FixedAlbumId(album: final fixed) => fixedAlbumName(fixed, texts),
  FolderAlbumId(folder: PhotoFolder(path: '', isInternal: true)) => texts.internalStorage,
  PersonAlbumId() => album.name.isEmpty ? texts.unnamedPerson : album.name,
  MessengerAlbumId() || FolderAlbumId() || SavedAlbumId() => album.name,
};

/// What a part of the Albums tab is called (COL-1).
String sectionName(AlbumSection section, AppLocalizations texts) => switch (section) {
  AlbumSection.frequent => texts.frequentlyUsed,
  AlbumSection.other => texts.otherAlbums,
  AlbumSection.people => texts.people,
};
