import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// State of the Albums tab: its tiles, the opened album, and the commands on albums (3.4).
class AlbumsController extends ChangeNotifier {
  /// Creates the state.
  AlbumsController({required this._photos, required this._settings});

  static final _log = Logger('AlbumsController');

  final PhotoRepository _photos;
  final AppSettings _settings;
  StreamSubscription<void>? _subscription;
  List<FolderContent>? _contents;
  PhotoGroup _favourites = PhotoGroup.empty;
  PhotoGroup _tagged = PhotoGroup.empty;
  PhotoGroup _bin = PhotoGroup.empty;
  List<(SavedAlbum, PhotoGroup)> _saved = const [];
  Set<String> _vanished = const {};
  int _request = 0;
  bool _disposed = false;

  /// The tiles, `null` until they are known.
  AlbumBoard? get board => _board;
  AlbumBoard? _board;

  /// Whether the last attempt to read the albums failed.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  /// The album whose photos take the place of the tiles (COL-11).
  Album? get opened => _opened;
  Album? _opened;

  /// Called when the opened album was closed because it has no tile any more (GAL-38).
  VoidCallback? onGone;

  /// Order of "Other albums".
  AlbumOrder get order => _settings.albums.order;

  /// Reads the albums and follows changes from then on.
  Future<void> load() async {
    _subscription = _photos.changes.listen((_) => unawaited(_read()));
    _settings.addListener(_arrange);
    await _read();
  }

  /// Looks again whether albums were changed by other apps (ALB-5).
  Future<void> refresh() => _read();

  Future<void> _read() async {
    final request = ++_request;
    List<FolderContent>? contents;
    var vanished = const <String>{};
    var tags = (favourites: PhotoGroup.empty, tagged: PhotoGroup.empty);
    var saved = const <(SavedAlbum, PhotoGroup)>[];
    var bin = PhotoGroup.empty;
    try {
      (contents, tags, saved, bin) = await (
        _photos.folderContents(),
        _photos.tagContents(),
        _photos.savedAlbums(),
        _photos.binContent(),
      ).wait;
      vanished = await _findVanished(contents);
    } on Exception catch (e, s) {
      _log.severe('The albums could not be read', e, s);
    }
    // A later request makes this answer worthless.
    if (_disposed || request != _request) return;
    _hasFailed = contents == null;
    if (contents == null) {
      notifyListeners();
      return;
    }
    _contents = contents;
    _favourites = tags.favourites;
    _tagged = tags.tagged;
    _bin = bin;
    _saved = saved;
    _vanished = vanished;
    _arrange();
  }

  /// Albums the user created and that another app removed.
  Future<Set<String>> _findVanished(List<FolderContent> contents) async {
    final filled = {for (final content in contents) content.folder.key};
    return {
      for (final CreatedAlbum(:folder) in _settings.albums.created)
        if (!filled.contains(folder.key) && !await _photos.folderExists(folder)) folder.key,
    };
  }

  void _arrange() {
    final contents = _contents;
    if (contents == null || _disposed) return;
    final options = _settings.library;
    var choices = _settings.albums;
    for (final CreatedAlbum(:folder) in _settings.albums.created) {
      if (_vanished.contains(folder.key)) choices = choices.withoutCreated(folder);
    }
    final board = arrangeAlbums(
      // The new contents come a moment after an album was hidden.
      [
        for (final content in contents)
          if (!options.isHidden(content.folder)) content,
      ],
      options: options,
      choices: choices,
      favourites: _favourites,
      tagged: _tagged,
      bin: _bin,
      saved: _saved,
    );
    _board = board;
    if (_opened case final opened?) {
      _opened = board.find(opened.id);
      if (_opened == null) onGone?.call();
    }
    notifyListeners();
  }

  /// Opens [album] in place of the tiles.
  void open(Album album) {
    _opened = album;
    notifyListeners();
  }

  /// Returns to the tiles. Returns whether an album was open.
  bool close() {
    if (_opened == null) return false;
    _opened = null;
    notifyListeners();
    return true;
  }

  /// The user chose [field] in the list of orders (COL-19).
  Future<void> chooseOrder(AlbumField field) => _settings.setAlbums(_settings.albums.ordered(order.choose(field)));

  /// Moves [album] to "Frequently used" or back (COL-10).
  Future<void> setFrequent(Album album, {required bool isFrequent}) =>
      _settings.setAlbums(_settings.albums.withFrequent(album.id, isFrequent: isFrequent));

  /// Creates an album called [name] (COL-22). Throws a [FolderException].
  Future<void> create(String name) async {
    final folder = await _photos.createFolder(name.trim());
    _vanished = {..._vanished}..remove(folder.key);
    // A folder of this name may have been hidden before it was removed. The new one is to be seen.
    if (_settings.library.isHidden(folder)) {
      await _settings.setLibrary(_settings.library.withHidden(FolderAlbumId(folder), isHidden: false));
    }
    await _settings.setAlbums(
      _settings.albums
          .withHiddenFromAll(folder, isHidden: false)
          .withCreated(folder, DateTime.now().millisecondsSinceEpoch),
    );
  }

  /// Gives [folder] another name or path (13.2). Throws a [FolderException].
  Future<void> rename(PhotoFolder folder, String text) async {
    final renamed = await _photos.renameFolder(folder, text);
    await (
      _settings.setLibrary(_settings.library.renamed(folder, renamed)),
      _settings.setAlbums(_settings.albums.renamed(folder, renamed)),
    ).wait;
  }

  /// Gives a saved album another name. Throws a [FolderException].
  Future<void> renameSaved(SavedAlbumId id, String name) async {
    final renamed = await _photos.renameSavedAlbum(id, name);
    await _settings.setAlbums(_settings.albums.savedMoved(id, renamed));
  }

  /// The photos [album] shows now.
  Future<PhotoList> photosOf(Album album) => _photos.photos(switch (album.saved) {
    final saved? => FilteredPhotos(saved.filter),
    null => AlbumPhotos(album.id),
  }, SortOrder.initial);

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

  /// How the album of [folder] is deleted after its photos, and brought back. The folder is removed if nothing else
  /// is in it.
  AlbumRemoval removalOfFolder(PhotoFolder folder) {
    final created = _settings.albums.created.where((album) => album.folder.key == folder.key).firstOrNull;
    return AlbumRemoval(
      remove: () => deleteEmpty(folder),
      undo: () async {
        if (created != null) await _settings.setAlbums(_settings.albums.withCreated(created.folder, created.time));
      },
    );
  }

  /// Hides [album] in this app only (COL-13).
  Future<void> hide(Album album) => _settings.setLibrary(_settings.library.withHidden(album.id, isHidden: true));

  /// The other albums that vanish with [folder] if it is hidden from all apps (COL-23).
  List<Album> albumsBelow(PhotoFolder folder) => [
    for (final album in [...?_board?.frequent, ...?_board?.other])
      if (album.id case FolderAlbumId(folder: final other) when other.key != folder.key && isFolderIn(other, folder))
        album,
  ];

  /// Hides [album], whose folder is [folder], from all apps (COL-23). Throws a [FolderException].
  Future<void> hideFromAll(Album album, PhotoFolder folder) async {
    final hidden = PhotoFolder(volume: folder.volume, path: folder.path, count: album.count);
    // Remembered first: a folder that is hidden but in no list could not be shown again.
    await _settings.setAlbums(_settings.albums.withHiddenFromAll(hidden, isHidden: true));
    try {
      await _photos.setHiddenFromAllApps(folder, isHidden: true);
    } on FolderException {
      await _settings.setAlbums(_settings.albums.withHiddenFromAll(hidden, isHidden: false));
      rethrow;
    }
  }

  /// Removes the album of the empty [folder]. Returns whether the folder is gone too; it stays if other files are
  /// in it. Throws a [FolderException].
  Future<bool> deleteEmpty(PhotoFolder folder) async {
    final isRemoved = await _photos.removeEmptyFolder(folder);
    await _settings.setAlbums(_settings.albums.withoutCreated(folder));
    return isRemoved;
  }

  @override
  void dispose() {
    _disposed = true;
    _settings.removeListener(_arrange);
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
