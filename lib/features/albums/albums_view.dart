import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/name_dialog.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Space between tiles. The setting for photos does not apply (COL-2).
const double _tileGap = 8;

/// Width of a tile from which the number of tiles in a row follows: 2 on a phone in portrait.
const double _tileWidth = 200;

/// Room for the floating buttons below the last tile.
const double _buttonRoom = 88;

/// A finger moves so far without meaning it.
const double _tremble = 16;

/// The Albums tab: the tiles, and in their place the photos of the opened album (3.4).
class AlbumsView extends StatefulWidget {
  /// Creates the tab.
  const AlbumsView({
    required this.controller,
    required this.photos,
    required this.commands,
    required this.empty,
    required this.openedBuilder,
    required this.askForFiles,
    required this.onHidden,
    required this.onSearch,
    required this.onSettings,
    super.key,
  });

  /// State of the tab.
  final AlbumsController controller;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Deletes the photos of an album.
  final PhotoCommands commands;

  /// Shown if there are no albums.
  final Widget empty;

  /// Builds the photos of an album.
  final Widget Function(BuildContext context, Album album) openedBuilder;

  /// Whether files may be changed. Asks the user if not.
  final Future<bool> Function() askForFiles;

  /// Called after an album was hidden in the app.
  final VoidCallback onHidden;

  /// Opens the search.
  final VoidCallback onSearch;

  /// Opens the settings.
  final VoidCallback onSettings;

  @override
  State<AlbumsView> createState() => _AlbumsViewState();
}

class _AlbumsViewState extends State<AlbumsView> with SingleTickerProviderStateMixin {
  late final _opening = AnimationController(vsync: this, duration: const Duration(milliseconds: 250));
  final _area = GlobalKey();

  /// The opened album, and after closing it as long as it shrinks.
  Album? _shown;

  /// Place of the tile the album was opened from.
  Rect _origin = Rect.zero;
  bool _hasButtons = true;

  /// Where scrolling last changed its direction.
  double _turn = 0;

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
    if (mounted && !widget.commands.isTelling) _tell(AppLocalizations.of(context).albumGone);
  }

  void _open(BuildContext tile, Album album) {
    final (box, area) = (tile.findRenderObject(), _area.currentContext?.findRenderObject());
    if (box is RenderBox && area is RenderBox) {
      _origin = box.localToGlobal(Offset.zero, ancestor: area) & box.size;
    }
    _controller.open(album);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final metrics = notification.metrics;
    // How far the list was moved against the direction that counted last.
    final pixels = metrics.pixels.clamp(metrics.minScrollExtent, metrics.maxScrollExtent);
    _turn = _hasButtons ? min(_turn, pixels) : max(_turn, pixels);
    final hasTurned = (pixels - _turn).abs() > _tremble;
    final show = metrics.extentAfter <= 0 || (hasTurned ? !_hasButtons : _hasButtons);
    if (show != _hasButtons) {
      _turn = pixels;
      setState(() => _hasButtons = show);
    }
    return false;
  }

  static String _fieldName(AlbumField field, AppLocalizations texts) => switch (field) {
    AlbumField.date => texts.sortDate,
    AlbumField.name => texts.sortName,
    AlbumField.number => texts.sortNumber,
    AlbumField.size => texts.sortSize,
  };

  Future<void> _chooseOrder() async {
    final texts = AppLocalizations.of(context);
    final order = _controller.order;
    final chosen = await showMenuSheet<AlbumField>(
      context,
      title: texts.sortAlbumsTitle,
      children: [
        for (final field in AlbumField.values)
          ListTile(
            title: Text(_fieldName(field, texts)),
            selected: field == order.field,
            trailing: field == order.field ? Icon(order.descending ? Icons.arrow_downward : Icons.arrow_upward) : null,
            onTap: () => Navigator.pop(context, field),
          ),
      ],
    );
    if (chosen != null) await _controller.chooseOrder(chosen);
  }

  Future<void> _openMenu() async {
    final texts = AppLocalizations.of(context);
    await _run(
      await showMenuSheet<AsyncCallback>(
        context,
        children: [
          _item(Icons.sort, texts.sortAlbums, _chooseOrder),
          _item(Icons.settings_outlined, texts.settings, () async => widget.onSettings()),
        ],
      ),
    );
  }

  /// Commands of an album (COL-12).
  Future<void> _openAlbumMenu(Album album) async {
    if (PinnedScope.read(context)?.value ?? false) return;
    final texts = AppLocalizations.of(context);
    final id = album.id;
    if (id is FixedAlbumId) return _tell(texts.albumBelongsToApp);
    final folder = id is FolderAlbumId ? id.folder : null;
    final saved = id is SavedAlbumId ? id : null;
    final isFrequent = _controller.board?.frequent.any((other) => other.id == id) ?? false;
    await _run(
      await showMenuSheet<AsyncCallback>(
        context,
        title: albumName(album, texts),
        children: [
          _item(
            isFrequent ? Icons.vertical_align_bottom : Icons.vertical_align_top,
            isFrequent ? texts.excludeFromFrequent : texts.moveToFrequent,
            () => _controller.setFrequent(album, isFrequent: !isFrequent),
          ),
          if (saved == null) _item(Icons.visibility_off_outlined, texts.hide, () => _hide(album)),
          // Greyed out for a messenger (COL-14), and not there where Android ignores it (COL-23).
          if (saved == null && (folder == null || canHideFromAllApps(folder)))
            _item(
              Icons.phonelink_erase_outlined,
              texts.hideFromAll,
              folder == null ? null : () => _hideFromAll(album, folder),
            ),
          _item(
            Icons.drive_file_rename_outline,
            texts.rename,
            saved != null
                ? () => _askName(saved.name, (name) => _controller.renameSaved(saved, name))
                : folder == null || !canRenameFolder(folder)
                ? null
                : () => _rename(folder),
          ),
          if (folder != null) _item(Icons.delete_outline, texts.delete, () => _delete(album, folder)),
          if (saved != null) _item(Icons.delete_outline, texts.delete, () => _deleteSaved(album, saved)),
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

  Future<void> _create() {
    final texts = AppLocalizations.of(context);
    return showNameDialog(context, title: texts.newAlbum, action: texts.create, submit: _controller.create);
  }

  Future<void> _rename(PhotoFolder folder) =>
      _askName(folder.path.substring(folder.path.lastIndexOf('/') + 1), (name) => _controller.rename(folder, name));

  Future<void> _askName(String initial, Future<void> Function(String name) submit) async {
    if (!await _mayChangeFiles() || !mounted) return;
    final texts = AppLocalizations.of(context);
    await showNameDialog(context, title: texts.rename, action: texts.rename, initial: initial, submit: submit);
  }

  Future<void> _deleteSaved(Album album, SavedAlbumId id) async {
    final texts = AppLocalizations.of(context);
    final saved = album.saved;
    final photos = await _controller.photosOf(album);
    if (!mounted) return;
    if (photos.isEmpty || saved == null) {
      final agreed = await _ask(
        title: texts.deleteSavedAlbum(id.name),
        action: texts.delete,
        text: texts.deleteSavedAlbumText,
      );
      if (agreed && await _mayChangeFiles()) await _controller.deleteSaved(id);
      return;
    }
    final withContent = await _askForContent(id.name, photos);
    if (withContent == null || !await _mayChangeFiles() || !mounted) return;
    if (!withContent) return _controller.deleteSaved(id);
    await widget.commands.delete(context, _idsOf(photos), album: _controller.removalOfSaved(saved));
  }

  static List<PhotoId> _idsOf(PhotoList photos) => [for (final id in photos.ids) PhotoId(id)];

  /// Whether the photos a saved album shows are deleted with it (ALB-10). `null` if nothing is deleted.
  Future<bool?> _askForContent(String name, PhotoList photos) {
    final texts = AppLocalizations.of(context);
    final videos = photos.kinds.where((kind) => kind == PhotoKind.video.index).length;
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(texts.deleteContent),
        content: SingleChildScrollView(
          child: Text(
            texts.deleteContentText(name, texts.countPhotos(photos.length - videos), texts.countVideos(videos)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.answerNo)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.answerYes)),
        ],
      ),
    );
  }

  Future<void> _hide(Album album) async {
    final texts = AppLocalizations.of(context);
    await _controller.hide(album);
    widget.onHidden();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(texts.hiddenTitle(albumName(album, texts))),
        content: SingleChildScrollView(child: Text(texts.hiddenNotice)),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(texts.ok))],
      ),
    );
  }

  Future<bool> _ask({required String title, required String action, String? text}) async {
    final texts = AppLocalizations.of(context);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: text == null ? null : SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    return agreed ?? false;
  }

  Future<void> _hideFromAll(Album album, PhotoFolder folder) async {
    final texts = AppLocalizations.of(context);
    final below = _controller.albumsBelow(folder);
    final names = below.map((album) => albumName(album, texts)).join(', ');
    final agreed = await _ask(
      title: texts.hideFromAll,
      action: texts.hide,
      text: [if (below.isNotEmpty) texts.hideAlsoAlbums(names), texts.hideFromAllText].join('\n\n'),
    );
    if (!agreed || !await _mayChangeFiles()) return;
    await _controller.hideFromAll(album, folder);
  }

  Future<void> _delete(Album album, PhotoFolder folder) async {
    final texts = AppLocalizations.of(context);
    final photos = await _controller.photosOf(album);
    if (!mounted) return;
    if (!photos.isEmpty) {
      final agreed = await _ask(
        title: texts.deleteAlbum(albumName(album, texts)),
        action: texts.delete,
        text: texts.deleteAlbumText(photos.length),
      );
      if (!agreed || !mounted) return;
      await widget.commands.delete(context, _idsOf(photos), album: _controller.removalOfFolder(folder));
      return;
    }
    final agreed = await _ask(title: texts.deleteEmptyAlbum(albumName(album, texts)), action: texts.delete);
    if (!agreed) return;
    final isRemoved = await _controller.deleteEmpty(folder);
    if (!isRemoved && mounted) _tell(texts.folderNotEmpty);
  }

  List<Widget> _buildPart(String title, List<Album> albums, double width) {
    final columns = columnsFor(width: width, cellWidth: _tileWidth);
    final side = (width - (columns - 1) * _tileGap) / columns;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        ),
      ),
      SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: _tileGap,
          crossAxisSpacing: _tileGap,
        ),
        itemCount: albums.length,
        itemBuilder: (context, index) => Builder(
          key: ValueKey(albums[index].id.key),
          builder: (tile) => AlbumTile(
            album: albums[index],
            photos: widget.photos,
            side: side,
            onTap: () => _open(tile, albums[index]),
            onLongPress: () => unawaited(_openAlbumMenu(albums[index])),
          ),
        ),
      ),
    ];
  }

  Widget _buildTiles(AlbumBoard board, double width) {
    final isPinned = PinnedScope.of(context);
    final texts = AppLocalizations.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final isEmpty = board.frequent.isEmpty && board.other.isEmpty;
    final hasButtons = _hasButtons || isEmpty;
    return Stack(
      children: [
        Positioned.fill(
          child: isEmpty
              ? widget.empty
              : NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: CustomScrollView(
                    key: const PageStorageKey('albums'),
                    slivers: [
                      if (!isPinned) SliverToBoxAdapter(child: _SearchBar(onTap: widget.onSearch)),
                      if (board.frequent.isNotEmpty) ..._buildPart(texts.frequentlyUsed, board.frequent, width),
                      if (board.other.isNotEmpty) ..._buildPart(texts.otherAlbums, board.other, width),
                      SliverToBoxAdapter(child: SizedBox(height: bottom + _buttonRoom)),
                    ],
                  ),
                ),
        ),
        PositionedDirectional(
          start: 16,
          end: 16,
          bottom: bottom + 16,
          child: IgnorePointer(
            ignoring: !hasButtons,
            child: ExcludeSemantics(
              excluding: !hasButtons,
              child: AnimatedOpacity(
                opacity: hasButtons ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (isPinned)
                      const SizedBox.shrink()
                    else
                      FloatingActionButton(
                        heroTag: null,
                        tooltip: texts.newAlbum,
                        onPressed: () => unawaited(_create()),
                        child: const Icon(Icons.add),
                      ),
                    FloatingActionButton(
                      heroTag: null,
                      tooltip: texts.more,
                      onPressed: () => unawaited(isPinned ? showPinnedMenu(context) : _openMenu()),
                      child: const Icon(Icons.more_vert),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The opened album, growing out of its tile (LOK-2), or fading in if the user wants less movement (LOK-3).
  Widget _buildOpened(Album album, Size size) {
    final opened = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: widget.openedBuilder(context, album),
    );
    final isStill = MediaQuery.disableAnimationsOf(context);
    final full = Offset.zero & size;
    return AnimatedBuilder(
      animation: _opening,
      builder: (context, child) {
        final step = Curves.easeInOut.transform(_opening.value);
        // After turning the screen the tile may be elsewhere.
        final origin = _origin.isEmpty || !_origin.overlaps(full)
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
      final board = _controller.board;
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
                child: ExcludeSemantics(excluding: shown != null, child: _buildTiles(board, box.maxWidth)),
              ),
            ),
            if (shown != null) _buildOpened(shown, box.biggest),
          ],
        ),
      );
    },
  );
}

/// The way to the search, above the albums and scrolling with them.
class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    return Semantics(
      button: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Material(
          color: colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Icon(Icons.search),
                  const SizedBox(width: 12),
                  Expanded(child: Text(AppLocalizations.of(context).search, style: textTheme.bodyLarge)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
