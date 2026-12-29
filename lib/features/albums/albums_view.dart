import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/albums/album_order_menu.dart';
import 'package:simplyphoto/features/albums/album_pager.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/features/albums/face_picker_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/album_questions.dart';
import 'package:simplyphoto/shared/copy_or_move.dart';
import 'package:simplyphoto/shared/folder_changes.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/name_dialog.dart';
import 'package:simplyphoto/shared/person_question.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Builds the photos of the opened [album], or of one beside it. `onHide` asks how the album is hidden, `null` if it
/// cannot be.
typedef OpenedAlbumBuilder = Widget Function(
  BuildContext context,
  Album album, {
  required bool isCurrent,
  required VoidCallback? onHide,
});

/// The Albums tab: the tiles, and in their place the photos of the opened album (3.4).
class AlbumsView extends StatefulWidget {
  /// Creates the tab.
  const AlbumsView({
    required this.controller,
    required this.photos,
    required this.commands,
    required this.empty,
    required this.openedBuilder,
    required this.canSwipe,
    required this.askForFiles,
    required this.onHidden,
    required this.onSlideshow,
    required this.onSearch,
    required this.onSettings,
    required this.onAbout,
    super.key,
  });

  /// State of the tab.
  final AlbumsController controller;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Deletes, copies and moves the photos of albums.
  final PhotoCommands commands;

  /// Shown if there are no albums.
  final Widget empty;

  /// Builds the photos of an album.
  final OpenedAlbumBuilder openedBuilder;

  /// Whether a swipe over the opened album leads to the next one now (COL-26).
  final bool Function() canSwipe;

  /// Whether files may be changed. Asks the user if not.
  final Future<bool> Function() askForFiles;

  /// Called after an album was hidden in the app.
  final VoidCallback onHidden;

  /// Starts a slideshow of the photos of albums, in the order given or else in that of all albums.
  final Future<void> Function(List<PhotoId> photos, SortOrder? order) onSlideshow;

  /// Opens the search.
  final VoidCallback onSearch;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  @override
  State<AlbumsView> createState() => _AlbumsViewState();
}

class _AlbumsViewState extends State<AlbumsView> with SingleTickerProviderStateMixin {
  static final _log = Logger('AlbumsView');

  late final _opening = AnimationController(vsync: this, duration: const Duration(milliseconds: 250));
  final _area = GlobalKey();

  /// The opened album, and after closing it as long as it shrinks.
  Album? _shown;

  /// Place of the tile the album was opened from.
  Rect _origin = Rect.zero;
  AlbumId? _originAlbum;

  /// Whether albums are being hidden here. The user knows then why the opened one is gone.
  bool _isHiding = false;

  AlbumsController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller
      ..addListener(_follow)
      ..onGone = _tellGone;
    _opening.addStatusListener((status) {
      setState(() {
        if (status == AnimationStatus.dismissed && _controller.opened == null) _shown = null;
      });
    });
    _shown = _controller.opened;
    if (_shown != null) _opening.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!PinnedScope.of(context) || !_controller.isSelecting) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.clearSelection();
    });
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_follow)
      ..onGone = null;
    _opening.dispose();
    super.dispose();
  }

  void _follow() {
    final opened = _controller.opened;
    if (opened != null) {
      setState(() => _shown = opened);
      if (!_opening.isForwardOrCompleted) unawaited(_opening.forward());
    } else if (_shown != null && _opening.isForwardOrCompleted) {
      unawaited(_opening.reverse());
    }
  }

  void _tell(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _tellGone() {
    // The user who just emptied the album knows it, and may want to undo that.
    if (mounted && !_isHiding && !widget.commands.isTelling) _tell(AppLocalizations.of(context).albumGone);
  }

  void _onTap(BuildContext tile, Album album) {
    if (_controller.isSelecting) return _controller.toggleSelected(album);
    final (box, area) = (tile.findRenderObject(), _area.currentContext?.findRenderObject());
    if (box is RenderBox && area is RenderBox) {
      _origin = box.localToGlobal(Offset.zero, ancestor: area) & box.size;
      _originAlbum = album.id;
    }
    _controller.open(album);
  }

  void _onLongPress(Album album) {
    final isPinned = PinnedScope.read(context)?.value ?? false;
    if (_controller.isPicking || isPinned || _controller.isSelected(album)) return;
    unawaited(HapticFeedback.selectionClick());
    _controller.selectUpTo(album);
  }

  Future<void> _chooseOrder() async {
    final chosen = await askAlbumOrder(context, _controller.order);
    if (chosen == null) return;
    _controller.showBeginning();
    await _controller.chooseOrder(chosen);
  }

  /// Commands on the selected albums that have no button, and what is always there (3.6). What does not work for all of
  /// them is inactive (COL-14).
  Future<void> _openMenu() async {
    final texts = AppLocalizations.of(context);
    final selected = _controller.selectedAlbums;
    final commands = _commands;
    final isFrequent = selected.isNotEmpty && selected.every(_controller.isFrequent);
    AsyncCallback? only(AlbumCommand command, AsyncCallback run) => commands.contains(command) ? run : null;
    await _run(
      await showMenuSheet<AsyncCallback>(
        context,
        children: [
          _item(
            Icons.drive_file_rename_outline,
            texts.rename,
            only(AlbumCommand.rename, () => _rename(selected.single)),
          ),
          _item(
            Icons.face_outlined,
            texts.chooseFace,
            only(AlbumCommand.chooseFace, () => _chooseFace(selected.single)),
          ),
          _item(Icons.merge, texts.merge, only(AlbumCommand.merge, () => _merge(selected))),
          _item(Icons.group_off_outlined, texts.wronglyGrouped, only(AlbumCommand.scatter, () => _scatter(selected))),
          _item(Icons.delete_outline, texts.delete, only(AlbumCommand.delete, () => _delete(selected))),
          _item(
            isFrequent ? Icons.vertical_align_bottom : Icons.vertical_align_top,
            isFrequent ? texts.excludeFromFrequent : texts.moveToFrequent,
            only(AlbumCommand.setFrequent, () async {
              await _controller.setFrequent(selected, isFrequent: !isFrequent);
              _controller.clearSelection();
            }),
          ),
          _item(Icons.select_all, texts.selectAll, () async => _controller.selectAll()),
          _item(Icons.play_arrow, texts.slideshow, only(AlbumCommand.slideshow, () => _startSlideshow(selected))),
          _item(Icons.location_on_outlined, texts.showInMap, only(AlbumCommand.showInMap, () => _showInMap(selected))),
          _item(Icons.settings_outlined, texts.settings, () async => widget.onSettings()),
          _item(Icons.help_outline, texts.about, () async => widget.onAbout()),
        ],
      ),
    );
  }

  /// What works for all selected albums.
  Set<AlbumCommand> get _commands => commandsFor([for (final album in _controller.selectedAlbums) album.id]);

  static List<PhotoFolder> _foldersOf(List<Album> albums) => [
    for (final album in albums)
      if (album.id case FolderAlbumId(:final folder))
        PhotoFolder(volume: folder.volume, path: folder.path, count: album.count),
  ];

  Future<void> _copyOrMove() async {
    final commands = _commands;
    final selected = _controller.selectedAlbums;
    final chosen = await askCopyOrMove(
      context,
      canMove: commands.contains(AlbumCommand.move),
      canCopy: commands.contains(AlbumCommand.copy),
    );
    if (chosen == null || !mounted) return;
    final isBegun = await widget.commands.transferAlbums(context, selected, chosen);
    if (isBegun && mounted) _controller.clearSelection();
  }

  /// The photos of all [albums], each once, as a photo can be in several of them. `null` if they cannot be read, which
  /// the user is told.
  Future<List<PhotoId>?> _photosIn(List<Album> albums) async {
    final ids = <PhotoId>{};
    try {
      for (final album in albums) {
        ids.addAll(_idsOf(await _controller.photosOf(album)));
      }
    } on Exception catch (e, s) {
      _log.severe('The photos of the albums could not be read', e, s);
      if (mounted) _tell(AppLocalizations.of(context).photosFailed);
      return null;
    }
    return ids.toList();
  }

  /// Shows the photos of all [albums] on one map. They stay selected (SEL-8).
  Future<void> _showInMap(List<Album> albums) async {
    final photos = await _photosIn(albums);
    if (photos != null && mounted) await widget.commands.showInMap(context, photos);
  }

  /// Shows the photos of all [albums] in one slideshow. They stay selected (SEL-8).
  Future<void> _startSlideshow(List<Album> albums) async {
    final photos = await _photosIn(albums);
    if (photos == null || !mounted) return;
    // A saved album has an order of its own (TAB-3).
    await widget.onSlideshow(photos, albums.length == 1 ? albums.single.saved?.order : null);
  }

  static bool _canHide(Set<AlbumCommand> commands) =>
      commands.contains(AlbumCommand.hide) || commands.contains(AlbumCommand.hideFromAll);

  /// Asks in which way [albums] are hidden (COL-13, COL-23).
  Future<void> _chooseHiding(List<Album> albums) async {
    final texts = AppLocalizations.of(context);
    final commands = commandsFor([for (final album in albums) album.id]);
    await _run(
      await showMenuSheet<AsyncCallback>(
        context,
        children: [
          MenuChoice<AsyncCallback>(
            icon: Icons.visibility_off_outlined,
            text: texts.hide,
            value: () => _hide(albums),
            isEnabled: commands.contains(AlbumCommand.hide),
          ),
          MenuChoice<AsyncCallback>(
            icon: Icons.phonelink_erase_outlined,
            text: texts.hideFromAll,
            value: () => _hideFromAll(albums),
            isEnabled: commands.contains(AlbumCommand.hideFromAll),
          ),
          MenuChoice<AsyncCallback>(icon: Icons.close, text: texts.cancel, value: null),
        ],
      ),
    );
  }

  Widget _item(IconData icon, String text, AsyncCallback? command) => Builder(
    builder: (context) => ListTile(
      leading: Icon(icon),
      title: Text(text),
      enabled: command != null,
      onTap: () => Navigator.pop(context, command),
    ),
  );

  Future<void> _run(AsyncCallback? command) async {
    if (command == null || !mounted) return;
    try {
      await command();
    } on FolderException {
      if (mounted) _tell(AppLocalizations.of(context).folderFailed);
    }
  }

  Future<bool> _mayChangeFiles() async {
    final isAllowed = await widget.askForFiles();
    if (!mounted) return false;
    if (!isAllowed) _tell(AppLocalizations.of(context).needsFiles);
    return isAllowed;
  }

  Future<void> _create() async {
    final texts = AppLocalizations.of(context);
    PhotoFolder? created;
    await showNameDialog(
      context,
      title: texts.newAlbum,
      action: texts.create,
      submit: (name) async => created = await _controller.create(name),
    );
    if (created case final folder? when mounted) _reveal(FolderAlbumId(folder));
  }

  /// Shows the tile of the new album [id]. It is empty, and so often the last one (COL-22).
  void _reveal(AlbumId id) {
    if (_controller.section != AlbumSection.other || _controller.words.isNotEmpty) {
      _controller
        ..endSearch()
        ..closeSection();
      if (_controller.shown?.find(id) != null) return;
      _controller
        ..clearSelection()
        ..openSection(AlbumSection.other);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final (list, scroll) = (_controller.shown?.other ?? const <Album>[], _controller.scroll);
      final (index, width) = (list.indexWhere((album) => album.id == id), _area.currentContext?.size?.width);
      if (!mounted || _controller.section == null || index < 0 || width == null || !scroll.hasClients) return;
      scroll.jumpTo(math.min(albumTileOffset(index, width), scroll.position.maxScrollExtent));
    });
  }

  /// Gives a person a name, or takes it away. No file is renamed (PEO-9).
  Future<void> _renamePerson(int person, String name) {
    final texts = AppLocalizations.of(context);
    return showNameDialog(
      context,
      title: texts.rename,
      action: texts.rename,
      initial: name,
      hint: texts.personNameHint,
      submit: (name) async {
        try {
          if (await _giveName(person, name)) _controller.clearSelection();
        } on Exception catch (e, s) {
          _log.severe('A person could not be renamed', e, s);
          throw const FolderException(FolderProblem.failed);
        }
      },
    );
  }

  /// Calls [person] [name], after a question if somebody is called so already (PEO-10). Returns whether the user did
  /// not give up.
  Future<bool> _giveName(int person, String name) async {
    final people = widget.photos.people;
    final question = await people.sameName(person, name);
    if (question == null) {
      await people.setName(person, name);
      return true;
    }
    if (!mounted) return false;
    final isSame = await askSamePerson(context, photos: widget.photos, question: question, name: name.trim());
    if (isSame == null) return false;
    await (isSame ? people.merge([question.person, question.other]) : people.setName(person, name));
    return true;
  }

  /// Lets the user choose the face on the tile of [album] (PEO-24).
  Future<void> _chooseFace(Album album) async {
    final person = switch (album.id) {
      PersonAlbumId(:final person) => person,
      _ => throw StateError('Only the album of a person shows a face'),
    };
    final picked = await Navigator.of(context).push(
      MaterialPageRoute<PickedFace>(
        builder: (_) => FacePickerScreen(photos: widget.photos, person: person),
      ),
    );
    if (picked == null) return;
    try {
      await widget.photos.people.setMainFace(person, picked.photo);
      _controller.clearSelection();
    } on Exception catch (e, s) {
      _log.severe('The face of a person could not be chosen', e, s);
      if (mounted) _tell(AppLocalizations.of(context).actionFailed);
    }
  }

  /// Makes one album of [albums], which show the same person (PEO-20).
  Future<void> _merge(List<Album> albums) async {
    final name = await askToMerge(context, photos: widget.photos, albums: albums);
    if (name == null) return;
    // Whoever is called so already is no other person.
    final first = albums.firstWhere((album) => album.name == name, orElse: () => albums.first);
    final persons = [
      for (final album in {first, ...albums})
        if (album.id case PersonAlbumId(:final person)) person,
    ];
    try {
      await widget.photos.people.merge(persons);
      _controller.clearSelection();
      // Without a name of its own, the first one got that of another.
      final hasOtherName = name != first.name || name.isEmpty && albums.any((album) => album.name.isNotEmpty);
      if (mounted && hasOtherName) await _giveName(persons.first, name);
    } on Exception catch (e, s) {
      _log.severe('The albums could not be merged', e, s);
      if (mounted) _tell(AppLocalizations.of(context).actionFailed);
    }
  }

  /// Takes [albums] away, as each mixes different people or shows none (PEO-22).
  Future<void> _scatter(List<Album> albums) async {
    final (texts, messenger) = (AppLocalizations.of(context), ScaffoldMessenger.of(context));
    final names = {
      for (final album in albums)
        if (album.name.isNotEmpty) album.name,
    };
    if (names.isNotEmpty) {
      final agreed = await askWhether(
        context,
        title: texts.removePerson(names.join(', ')),
        action: texts.wronglyGrouped,
        text: texts.photosStay,
      );
      if (!agreed) return;
    }
    Future<void> run(Future<void> Function() change) async {
      try {
        await change();
      } on Exception catch (e, s) {
        _log.severe('What was wrongly grouped could not be saved', e, s);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(texts.actionFailed)));
      }
    }

    await run(() async {
      final undo = await widget.photos.people.scatter([
        for (final album in albums)
          if (album.id case PersonAlbumId(:final person)) person,
      ]);
      _controller.clearSelection();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('${texts.personsRemoved(albums.length)} ${texts.photosStay}'),
            duration: const Duration(seconds: 6),
            persist: false,
            action: SnackBarAction(label: texts.undo, onPressed: () => unawaited(run(undo))),
          ),
        );
    });
  }

  Future<void> _rename(Album album) async {
    if (album.id case PersonAlbumId(:final person)) return _renamePerson(person, album.name);
    if (!await _mayChangeFiles() || !mounted) return;
    final texts = AppLocalizations.of(context);
    final FolderChanges(:rename, :renameSaved) = _controller.changes;
    await showNameDialog(
      context,
      title: texts.rename,
      action: texts.rename,
      initial: switch (album.id) {
        FolderAlbumId(:final folder) => folder.path.substring(folder.path.lastIndexOf('/') + 1),
        _ => album.name,
      },
      submit: (name) async {
        await switch (album.id) {
          FolderAlbumId(:final folder) => rename(folder, name),
          final SavedAlbumId id => renameSaved(id, name),
          MessengerAlbumId() ||
          FixedAlbumId() ||
          PersonAlbumId() => throw StateError('This album has no name of its own'),
        };
        _controller.clearSelection();
      },
    );
  }

  static List<PhotoId> _idsOf(PhotoList photos) => [for (final id in photos.ids) PhotoId(id)];

  Future<void> _hide(List<Album> albums) async {
    final (texts, messenger) = (AppLocalizations.of(context), ScaffoldMessenger.of(context));
    Future<bool> set({required bool isHidden}) async {
      try {
        await _controller.setHidden(albums, isHidden: isHidden);
        return true;
      } on Exception catch (e, s) {
        _log.severe('Albums could not be hidden or shown', e, s);
        messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
        return false;
      }
    }

    _isHiding = true;
    final isHidden = await set(isHidden: true);
    _isHiding = false;
    if (!isHidden) return;
    _leaveHidden(albums);
    widget.onHidden();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(texts.albumsHidden(albums.length, albumName(albums.first, texts))),
          duration: const Duration(seconds: 6),
          persist: false,
          action: SnackBarAction(label: texts.undo, onPressed: () => unawaited(set(isHidden: false))),
        ),
      );
  }

  Future<void> _hideFromAll(List<Album> albums) async {
    final texts = AppLocalizations.of(context);
    final folders = _foldersOf(albums);
    final below = [for (final album in _controller.albumsBelow(folders)) albumName(album, texts)];
    if (!await askToHideFromAll(context, below: below) || !mounted || !await _mayChangeFiles()) return;
    _isHiding = true;
    try {
      for (final folder in folders) {
        await _controller.changes.hideFromAll(folder);
      }
    } finally {
      _isHiding = false;
    }
    _leaveHidden(albums);
  }

  /// [albums] are hidden: they are no longer selected, and an opened one makes room for the tiles (COL-27).
  void _leaveHidden(List<Album> albums) {
    _controller.clearSelection();
    if (albums.any((album) => album.id == _controller.opened?.id)) _controller.close();
  }

  /// Deletes albums after one question for all folders, and one for each saved album (COL-12, ALB-10).
  Future<void> _delete(List<Album> albums) async {
    await _deleteFolders([
      for (final album in albums)
        if (album.saved == null) album,
    ]);
    for (final saved in [for (final album in albums) ?album.saved]) {
      if (!mounted) return;
      await deleteSavedAlbum(
        context,
        saved,
        changes: _controller.changes,
        photos: widget.photos,
        commands: widget.commands,
        mayChangeFiles: _mayChangeFiles,
      );
    }
  }

  Future<void> _deleteFolders(List<Album> albums) async {
    if (albums.isEmpty) return;
    final texts = AppLocalizations.of(context);
    final folders = _foldersOf(albums);
    final ids = [for (final album in albums) ..._idsOf(await _controller.photosOf(album))];
    if (!mounted) return;
    final name = albumName(albums.first, texts);
    final agreed = await askWhether(
      context,
      title: switch (albums.length) {
        1 when ids.isEmpty => texts.deleteEmptyAlbum(name),
        1 => texts.deleteAlbum(name),
        final count => texts.deleteAlbums(count),
      },
      action: texts.delete,
      text: ids.isEmpty ? null : texts.deleteAlbumText(ids.length),
    );
    if (!agreed || !mounted) return;
    if (ids.isNotEmpty) {
      final isBegun = await widget.commands.delete(context, ids, album: _controller.removalOfFolders(folders));
      if (isBegun) _controller.clearSelection();
      return;
    }
    final isRemoved = await _controller.deleteEmpty(folders);
    if (!isRemoved && mounted) _tell(texts.folderNotEmpty);
  }

  /// The tiles of [section]. If some are left out, its title leads to all of them (COL-25). The title of an opened
  /// section is that of the screen.
  List<Widget> _buildPart(AlbumSection section, AlbumBoard shown, double width) => albumPart(
    context,
    title: _controller.isWhole || _controller.words.isNotEmpty
        ? sectionName(section, AppLocalizations.of(context))
        : null,
    albums: shown.of(section),
    width: width,
    total: switch (_controller.board?.of(section).length) {
      final total? when _controller.isWhole && total > shown.of(section).length => total,
      _ => null,
    },
    onOpen: _controller.canOpen(section) ? () => _controller.openSection(section) : null,
    tile: (tile, album, side) => AlbumTile(
      album: album,
      photos: widget.photos,
      side: side,
      isSelected: _controller.isSelected(album),
      onTap: () => _onTap(tile, album),
      onLongPress: () => _onLongPress(album),
    ),
  );

  /// The same buttons always, so that each keeps its place. What needs selected albums is inactive without them.
  List<ToolbarButton> _buildButtons(AppLocalizations texts) {
    final isPinned = PinnedScope.of(context);
    final commands = _commands;
    final isActive = !isPinned && !_controller.isPicking;
    return [
      if (isActive) ToolbarButton(icon: Icons.add, label: texts.newAlbum, onPressed: () => unawaited(_create())),
      if (!isPinned) ToolbarButton(icon: Icons.search, label: texts.search, onPressed: widget.onSearch),
      albumOrderButton(_controller.order, texts, onPressed: () => unawaited(_chooseOrder())),
      if (isActive) ...[
        ToolbarButton(
          icon: copyOrMoveIcon,
          label: texts.copyOrMove,
          onPressed: commands.contains(AlbumCommand.copy) || commands.contains(AlbumCommand.move)
              ? () => unawaited(_copyOrMove())
              : null,
        ),
        ToolbarButton(
          icon: Icons.visibility_off_outlined,
          label: texts.hide,
          onPressed: _canHide(commands) ? () => unawaited(_chooseHiding(_controller.selectedAlbums)) : null,
        ),
      ],
      if (!_controller.isPicking)
        ToolbarButton(
          icon: Icons.more_vert,
          label: texts.more,
          onPressed: () => unawaited(isPinned ? showPinnedMenu(context, onAbout: widget.onAbout) : _openMenu()),
        ),
    ];
  }

  Widget _buildTiles(AlbumBoard board) {
    final texts = AppLocalizations.of(context);
    final isEmpty = board.all.isEmpty;
    return ToolbarLayout(
      toolbar: (context, {required isVertical}) => PhotoToolbar(isVertical: isVertical, buttons: _buildButtons(texts)),
      builder: (context, bottomPadding) => isEmpty
          ? Padding(
              padding: EdgeInsets.only(bottom: bottomPadding),
              child: _controller.words.isEmpty
                  ? widget.empty
                  : MessageView(
                      icon: Icons.search_off,
                      text: texts.nothingFound(_controller.words),
                      action: texts.changeSearch,
                      onAction: widget.onSearch,
                    ),
            )
          : LayoutBuilder(
              builder: (context, box) {
                // How many tiles are shown depends on the columns.
                _controller.setColumns(albumColumnsIn(box.maxWidth));
                final shown = _controller.shown ?? board;
                return CustomScrollView(
                  key: _controller.isWhole ? const PageStorageKey('albums') : const ValueKey('some albums'),
                  controller: _controller.scroll,
                  slivers: [
                    for (final section in AlbumSection.values)
                      if (shown.of(section).isNotEmpty) ..._buildPart(section, shown, box.maxWidth),
                    SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
                  ],
                );
              },
            ),
    );
  }

  /// The opened album, growing out of its tile (LOK-2), or fading in if the user wants less movement (LOK-3).
  Widget _buildOpened(Album album, Size size) {
    final opened = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: AlbumPager(
        album: album,
        besideOf: _controller.besideOpened,
        canSwipe: widget.canSwipe,
        onMove: _controller.open,
        builder: (context, album, {required isCurrent}) => widget.openedBuilder(
          context,
          album,
          isCurrent: isCurrent,
          onHide: _canHide(commandsFor([album.id])) ? () => unawaited(_chooseHiding([album])) : null,
        ),
      ),
    );
    final isStill = MediaQuery.disableAnimationsOf(context);
    final full = Offset.zero & size;
    return AnimatedBuilder(
      animation: _opening,
      builder: (context, child) {
        final step = Curves.easeInOut.transform(_opening.value);
        // After turning the screen the tile may be elsewhere, and after a swipe it is that of another album.
        final origin = _originAlbum != album.id || _origin.isEmpty || !_origin.overlaps(full)
            ? Rect.fromCenter(center: full.center, width: size.width / 2, height: size.width / 2)
            : _origin;
        return Positioned.fromRect(
          rect: isStill ? full : Rect.lerp(origin, full, step) ?? full,
          child: Opacity(opacity: isStill ? step : (step * 3).clamp(0, 1), child: child),
        );
      },
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        clipBehavior: Clip.hardEdge,
        child: SizedBox.fromSize(size: size, child: opened),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final board = _controller.shown;
      if (board == null) {
        return _controller.hasFailed
            ? MessageView(icon: Icons.error_outline, text: AppLocalizations.of(context).photosFailed)
            : const SizedBox.shrink();
      }
      final shown = _shown;
      return LayoutBuilder(
        key: _area,
        builder: (context, box) => Stack(
          children: [
            Positioned.fill(
              // Kept with its scroll position below the opened album (COL-11).
              child: Offstage(
                offstage: shown != null && _opening.isCompleted,
                child: ExcludeSemantics(excluding: shown != null, child: _buildTiles(board)),
              ),
            ),
            if (shown != null) _buildOpened(shown, box.biggest),
          ],
        ),
      );
    },
  );
}
