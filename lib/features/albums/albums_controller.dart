import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/folder_changes.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/top_line.dart';

/// State of the Albums tab: its tiles, the opened album, and the commands on albums (3.4).
class AlbumsController extends ChangeNotifier implements HeadedContent {
  /// Creates the state.
  AlbumsController({required this._photos, required this._settings, this.isPicking = false}) {
    for (final each in [_boardScroll, _listScroll]) {
      each.addListener(() => _isScrolled.value = scroll.hasClients && scroll.offset > 0);
    }
  }

  static final _log = Logger('AlbumsController');

  final PhotoRepository _photos;
  final AppSettings _settings;

  /// Renames, hides and deletes folders and saved albums.
  late final changes = FolderChanges(photos: _photos, settings: _settings);

  /// Whether photos are chosen for another app. Then albums are only opened, and deleted photos are not offered.
  final bool isPicking;
  StreamSubscription<void>? _subscription;
  List<FolderContent>? _contents;
  PhotoGroup _favourites = PhotoGroup.empty;
  PhotoGroup _tagged = PhotoGroup.empty;
  PhotoGroup _bin = PhotoGroup.empty;
  List<(SavedAlbum, PhotoGroup)> _saved = const [];
  List<PersonContent> _people = const [];
  Set<String> _vanished = const {};
  int _request = 0;
  bool _disposed = false;

  /// All tiles, `null` until they are known.
  AlbumBoard? get board => _board;
  AlbumBoard? _board;

  /// The tiles the user sees: those that a [search] found, all of the opened [section], or the first ones of each part.
  AlbumBoard? get shown => isWhole ? _board?.shortened(_tilesShown) : _reachable;

  /// The same with the albums that are left out only to keep the list short (COL-25).
  AlbumBoard? get _reachable {
    final (board, nameOf, section) = (_board, _nameOf, _section);
    if (nameOf != null) return board?.where((album) => isAlbumFound(nameOf(album), _words));
    return section == null ? board : board?.only(section);
  }

  /// The album [step] places after the opened one, `null` if there is none (COL-26).
  Album? besideOpened(int step) => switch (_opened) {
    final opened? => _reachable?.beside(opened.id, step),
    null => null,
  };

  /// The part of the tab whose albums are all shown, in place of the others (COL-25).
  AlbumSection? get section => _section;
  AlbumSection? _section;

  /// How many tiles of a part are shown while none is opened.
  int _tilesShown = fewestTiles;

  /// The tiles lie in [columns] columns now. May be called while the screen is being built.
  void setColumns(int columns) {
    final count = tilesShownIn(columns);
    if (count == _tilesShown) return;
    _tilesShown = count;
    if (!_dropUnseen()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  /// Whether all albums of [section] can be shown: not if that took selected ones of another part out of view.
  bool canOpen(AlbumSection section) {
    final keys = {for (final album in _board?.of(section) ?? const <Album>[]) album.id.key};
    return keys.isNotEmpty && keys.containsAll(_selected);
  }

  /// Shows all albums of [section] and nothing else (COL-25).
  void openSection(AlbumSection section) {
    if (!canOpen(section)) return;
    _section = section;
    _beginList();
    notifyListeners();
  }

  /// Returns to the first albums of all parts. Returns whether one was open.
  bool closeSection() {
    if (_section == null) return false;
    _section = null;
    _dropUnseen();
    notifyListeners();
    return true;
  }

  /// Heading of what takes the place of all parts, `null` while they are shown (GAL-37).
  String? title(AppLocalizations texts) => switch (_section) {
    _ when _words.isNotEmpty => texts.searchHeading(_words),
    final section? => sectionName(section, texts),
    null => null,
  };

  /// Whatever is selected can be seen (COL-24). Returns whether that changed the selection.
  bool _dropUnseen() {
    if (_selected.isEmpty) return false;
    final count = _selected.length;
    _selected.retainAll({for (final album in shown?.all ?? const <Album>[]) album.id.key});
    return _selected.length != count;
  }

  /// What is searched for in the names of the albums, empty if nothing (SEA-20).
  String get words => _words;
  String _words = '';
  String Function(Album album)? _nameOf;

  /// Shows only albums with [text] in their name. [nameOf] tells the name on the screen. An empty text shows all.
  void search(String text, {required String Function(Album album) nameOf}) {
    _words = text.trim();
    _nameOf = _words.isEmpty ? null : nameOf;
    _selected.clear();
    _beginList();
    notifyListeners();
  }

  /// Shows all albums again. Returns whether there was a search.
  bool endSearch() {
    if (_words.isEmpty) return false;
    search('', nameOf: (album) => album.name);
    return true;
  }

  /// Whether all parts are shown, neither found albums nor those of one [section].
  bool get isWhole => _section == null && _words.isEmpty;

  /// The place in the tiles. That in all parts is kept while others are shown (COL-25).
  ScrollController get scroll => isWhole ? _boardScroll : _listScroll;
  final _boardScroll = ScrollController();
  final _listScroll = ScrollController(keepScrollOffset: false);

  void _beginList() {
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
    _isScrolled.value = false;
  }

  @override
  ValueListenable<bool> get isScrolled => _isScrolled;
  final _isScrolled = ValueNotifier(false);

  @override
  void showBeginning() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  int? get shownCount => shown?.all.length;

  /// Keys of the selected albums.
  final _selected = <String>{};

  /// Whether albums are being selected (COL-24).
  bool get isSelecting => _selected.isNotEmpty;

  /// Number of selected albums.
  int get selectedCount => _selected.length;

  /// Whether [album] is selected.
  bool isSelected(Album album) => _selected.contains(album.id.key);

  /// The selected albums in the order shown.
  List<Album> get selectedAlbums => [...?shown?.all.where(isSelected)];

  /// Adds [album] to the selection or takes it away. The last one taken away ends it.
  void toggleSelected(Album album) {
    if (!_selected.remove(album.id.key)) _selected.add(album.id.key);
    notifyListeners();
  }

  /// Selects [album] and all between it and the nearest selected one, as with photos (SEL-3).
  void selectUpTo(Album album) {
    final all = shown?.all ?? const <Album>[];
    final index = all.indexWhere((other) => other.id == album.id);
    if (index < 0) return;
    final (first, last) = rangeToNearest(index, length: all.length, isSelected: (other) => isSelected(all[other]));
    _selected.addAll([for (final other in all.getRange(first, last + 1)) other.id.key]);
    notifyListeners();
  }

  /// Selects every album shown.
  void selectAll() {
    _selected.addAll([for (final album in shown?.all ?? const <Album>[]) album.id.key]);
    notifyListeners();
  }

  /// Ends selecting. Returns whether albums were selected.
  bool clearSelection() {
    if (_selected.isEmpty) return false;
    _selected.clear();
    notifyListeners();
    return true;
  }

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
    var people = const <PersonContent>[];
    try {
      (contents, tags, saved, bin, people) = await (
        _photos.folderContents(),
        _photos.tagContents(),
        _photos.savedAlbums(),
        _photos.binContent(),
        _photos.people.contents(),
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
    _people = people;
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
      bin: isPicking ? PhotoGroup.empty : _bin,
      saved: _saved,
      people: _people,
    );
    _board = board;
    if (_opened case final opened?) {
      _opened = board.find(opened.id);
      if (_opened == null) onGone?.call();
    }
    if (_section case final section? when board.of(section).isEmpty) _section = null;
    _dropUnseen();
    notifyListeners();
  }

  /// Opens [album] in place of the tiles.
  void open(Album album) {
    _selected.clear();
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

  /// Whether [album] is in "Frequently used".
  bool isFrequent(Album album) => _board?.frequent.any((other) => other.id == album.id) ?? false;

  /// Moves [albums] to "Frequently used" or back (COL-10).
  Future<void> setFrequent(List<Album> albums, {required bool isFrequent}) => _settings.setAlbums(
    albums.fold(_settings.albums, (choices, album) => choices.withFrequent(album.id, isFrequent: isFrequent)),
  );

  /// Creates an album called [name] and returns its folder (COL-22). Throws a [FolderException].
  Future<PhotoFolder> create(String name) async {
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
    return folder;
  }

  /// The photos [album] shows now.
  Future<PhotoList> photosOf(Album album) => _photos.photos(switch (album.saved) {
    final saved? => FilteredPhotos(saved.filter),
    null => AlbumPhotos(album.id),
  }, SortOrder.initial);

  /// How the albums of [folders] are deleted after their photos, and brought back. A folder is removed if nothing else
  /// is in it.
  AlbumRemoval removalOfFolders(List<PhotoFolder> folders) {
    final keys = {for (final folder in folders) folder.key};
    final created = _settings.albums.created.where((album) => keys.contains(album.folder.key)).toList();
    return AlbumRemoval(
      remove: () => deleteEmpty(folders),
      undo: () => _settings.setAlbums(
        created.fold(_settings.albums, (choices, album) => choices.withCreated(album.folder, album.time)),
      ),
    );
  }

  /// Hides [albums] in this app only, or shows them again (COL-13). Of a person only the album is
  /// hidden (PEO-23).
  Future<void> setHidden(List<Album> albums, {required bool isHidden}) async {
    final persons = <int>[];
    var options = _settings.library;
    for (final Album(:id) in albums) {
      if (id case PersonAlbumId(:final person)) {
        persons.add(person);
      } else {
        options = options.withHidden(id, isHidden: isHidden);
      }
    }
    if (persons.isNotEmpty) await _photos.people.setHidden(persons, isHidden: isHidden);
    if (persons.length < albums.length) await _settings.setLibrary(options);
  }

  /// The other albums that vanish with [folders] if these are hidden from all apps (COL-23).
  List<Album> albumsBelow(List<PhotoFolder> folders) => [
    for (final album in _board?.all ?? const <Album>[])
      if (album.id case FolderAlbumId(folder: final other)
          when folders.every((folder) => folder.key != other.key) && folders.any((folder) => isFolderIn(other, folder)))
        album,
  ];

  /// Removes the albums of the empty [folders]. Returns whether the folders are gone too; one stays if other files are
  /// in it. Throws a [FolderException].
  Future<bool> deleteEmpty(List<PhotoFolder> folders) async {
    var isGone = true;
    // A folder in another one goes first.
    for (final folder in [...folders]..sort((a, b) => b.path.length.compareTo(a.path.length))) {
      if (!await _photos.removeEmptyFolder(folder)) isGone = false;
      await _settings.setAlbums(_settings.albums.withoutCreated(folder));
    }
    return isGone;
  }

  @override
  void dispose() {
    _disposed = true;
    _settings.removeListener(_arrange);
    _boardScroll.dispose();
    _listScroll.dispose();
    _isScrolled.dispose();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
