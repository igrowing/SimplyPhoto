import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/albums/album_tile.dart';
import 'package:simplyphoto/features/albums/albums_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// Lets the user tap the album photos are copied or moved to (13.3). Returns its [PhotoFolder].
class DestinationScreen extends StatefulWidget {
  /// Creates the screen.
  const DestinationScreen({
    required this.photos,
    required this.settings,
    required this.title,
    required this.last,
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

  @override
  State<DestinationScreen> createState() => _DestinationScreenState();
}

class _DestinationScreenState extends State<DestinationScreen> {
  static final _log = Logger('DestinationScreen');

  // Without the recycle bin.
  late final _albums = AlbumsController(photos: widget.photos, settings: widget.settings, isPicking: true);

  PhotoFolder? _chosen;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_albums.load());
  }

  @override
  void dispose() {
    _albums.dispose();
    super.dispose();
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

  Widget _buildAlbums(AlbumBoard board, double width) {
    final texts = AppLocalizations.of(context);
    // Only an album that is one folder can receive photos.
    List<Album> receiving(List<Album> albums) => [
      for (final album in albums)
        if (album.id is FolderAlbumId) album,
    ];
    final (frequent, other) = (receiving(board.frequent), receiving(board.other));
    bool isLast(Album album) => switch (album.id) {
      FolderAlbumId(:final folder) => folder.key == widget.last?.key,
      _ => false,
    };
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
                onTap: () => setState(() => _chosen = folder),
              );
            },
          );
    return CustomScrollView(
      slivers: [
        ...part(texts.usedLast, [...frequent, ...other].where(isLast).toList()),
        ...part(texts.frequentlyUsed, frequent.where((album) => !isLast(album)).toList()),
        ...part(texts.otherAlbums, other.where((album) => !isLast(album)).toList()),
      ],
    );
  }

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
        child: ListenableBuilder(
          listenable: _albums,
          builder: (context, _) => switch (_albums.board) {
            final board? => LayoutBuilder(builder: (context, box) => _buildAlbums(board, box.maxWidth)),
            null when _albums.hasFailed => MessageView(icon: Icons.error_outline, text: texts.photosFailed),
            null => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}
