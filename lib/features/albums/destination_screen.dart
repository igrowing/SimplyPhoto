import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/albums/album_order_menu.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/name_dialog.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

/// Lets the user tap the album photos or albums are copied or moved to (13.3). Returns its [PhotoFolder].
class DestinationScreen extends StatefulWidget {
  /// Creates the screen.
  const DestinationScreen({
    required this.photos,
    required this.settings,
    required this.title,
    required this.last,
    this.albums = const [],
    super.key,
  });

  /// The library.
  final PhotoRepository photos;

  /// Which albums are shown, and in which order.
  final AppSettings settings;

  /// Names the purpose (FOL-1).
  final String title;

  /// The folder chosen the last time, offered first (FOL-10).
  final PhotoFolder? last;

  /// The folders of the albums that are copied or moved, which cannot go into themselves. Empty for photos.
  final List<PhotoFolder> albums;

  @override
  State<DestinationScreen> createState() => _DestinationScreenState();
}

class _DestinationScreenState extends State<DestinationScreen> {
  static final _log = Logger('DestinationScreen');

  // Without the recycle bin.
  late final _albums = AlbumsController(photos: widget.photos, settings: widget.settings, isPicking: true);

  final _search = TextEditingController();
  PhotoFolder? _chosen;
  bool _isBusy = false;
  bool _isSearching = false;

  /// Folders without photos of their own (FOL-16).
  List<Album> _parents = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_albums.load());
    unawaited(_loadParents());
  }

  @override
  void dispose() {
    _albums.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadParents() async {
    try {
      final folders = await widget.photos.folders();
      final parents = emptyDestinations(folders, options: widget.settings.library, choices: widget.settings.albums);
      if (!mounted) return;
      setState(
        () => _parents = [
          for (final folder in parents)
            Album(
              id: FolderAlbumId(folder),
              name: folder.isInternal ? folder.path : '${folder.volume}/${folder.path}',
              count: 0,
              bytes: 0,
              newest: 0,
              cover: const [],
            ),
        ],
      );
    } on Exception catch (e, s) {
      _log.severe('The folders above the albums could not be read', e, s);
    }
  }

  void _setSearching({required bool isSearching}) => setState(() {
    _isSearching = isSearching;
    _search.clear();
  });

  /// The new album is chosen at once.
  Future<void> _create() {
    final texts = AppLocalizations.of(context);
    return showNameDialog(
      context,
      title: texts.newAlbum,
      action: texts.create,
      submit: (name) async {
        final folder = await _albums.create(name);
        if (mounted) setState(() => _chosen = folder);
      },
    );
  }

  Future<void> _chooseOrder() async {
    final chosen = await askAlbumOrder(context, _albums.order);
    if (chosen != null) await _albums.chooseOrder(chosen);
  }

  /// Refuses a folder that cannot be written to (FOL-11).
  Future<void> _finish(PhotoFolder folder) async {
    setState(() => _isBusy = true);
    FailureReason? reason;
    try {
      reason = await widget.photos.checkFolder(folder);
    } on Exception catch (e, s) {
      _log.severe('A folder could not be checked', e, s);
      reason = FailureReason.other;
    }
    if (!mounted) return;
    if (reason == null) return Navigator.pop(context, folder);
    setState(() => _isBusy = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).folderRefused)));
  }

  bool _canReceive(Album album, AppLocalizations texts) => switch (album.id) {
    // Only an album that is one folder can receive photos, but not the root of a storage (FOL-16).
    FolderAlbumId(:final folder) =>
      folder.path.isNotEmpty &&
          !widget.albums.any((moved) => isFolderIn(folder, moved)) &&
          (!_isSearching || isAlbumFound(albumName(album, texts), _search.text)),
    _ => false,
  };

  Widget _buildAlbums(AlbumBoard board, double width, double bottomPadding) {
    final texts = AppLocalizations.of(context);
    List<Album> receiving(List<Album> albums) => [
      for (final album in albums)
        if (_canReceive(album, texts)) album,
    ];
    final (frequent, other) = (receiving(board.frequent), receiving(board.other));
    bool isLast(Album album) => switch (album.id) {
      FolderAlbumId(:final folder) => folder.key == widget.last?.key,
      _ => false,
    };
    // An album the user created can be such a folder too.
    final parents = receiving([
      for (final parent in _parents)
        if (board.find(parent.id) == null) parent,
    ]);
    List<Widget> part(String title, List<Album> albums) => albums.isEmpty
        ? const []
        : albumPart(
            context,
            title: title,
            albums: albums,
            width: width,
            tile: (context, album, side) {
              final folder = (album.id as FolderAlbumId).folder;
              return AlbumTile(
                album: album,
                photos: widget.photos,
                side: side,
                isSelected: folder.key == _chosen?.key,
                emptyIcon: parents.contains(album) ? Icons.folder_outlined : Icons.photo_album_outlined,
                onTap: () => setState(() => _chosen = folder),
              );
            },
          );
    if (frequent.isEmpty && other.isEmpty && parents.isEmpty) {
      return MessageView(
        icon: Icons.search_off,
        text: _isSearching ? texts.nothingFound(_search.text) : texts.nothingToShow,
      );
    }
    return CustomScrollView(
      slivers: [
        ...part(texts.usedLast, [...frequent, ...other, ...parents].where(isLast).toList()),
        ...part(texts.frequentlyUsed, frequent.where((album) => !isLast(album)).toList()),
        ...part(texts.otherAlbums, other.where((album) => !isLast(album)).toList()),
        ...part(texts.otherFolders, parents.where((album) => !isLast(album)).toList()),
        SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
      ],
    );
  }

  List<ToolbarButton> _buildButtons(AppLocalizations texts) => [
    ToolbarButton(icon: Icons.add, label: texts.newAlbum, onPressed: () => unawaited(_create())),
    ToolbarButton(
      icon: Icons.search,
      label: texts.search,
      onPressed: () => _setSearching(isSearching: !_isSearching),
    ),
    albumOrderButton(_albums.order, texts, onPressed: () => unawaited(_chooseOrder())),
  ];

  Widget _buildSearch(AppLocalizations texts) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
    child: TextField(
      controller: _search,
      autofocus: true,
      autocorrect: false,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        border: InputBorder.none,
        hintText: texts.albumNameHint,
        suffixIcon: IconButton(
          icon: const Icon(Icons.close),
          tooltip: texts.clear,
          onPressed: () => _setSearching(isSearching: false),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final chosen = _chosen;
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 96,
        leading: TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        title: Text(widget.title),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: FilledButton(
              onPressed: chosen == null || _isBusy ? null : () => unawaited(_finish(chosen)),
              child: Text(texts.ok),
            ),
          ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _albums,
          builder: (context, _) => switch (_albums.board) {
            final board? => Column(
              children: [
                if (_isSearching) _buildSearch(texts),
                Expanded(
                  child: ToolbarLayout(
                    toolbar: (context, {required isVertical}) =>
                        PhotoToolbar(isVertical: isVertical, buttons: _buildButtons(texts)),
                    builder: (context, bottomPadding) =>
                        LayoutBuilder(builder: (context, box) => _buildAlbums(board, box.maxWidth, bottomPadding)),
                  ),
                ),
              ],
            ),
            null when _albums.hasFailed => MessageView(icon: Icons.error_outline, text: texts.photosFailed),
            null => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}
