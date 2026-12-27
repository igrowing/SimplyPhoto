import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/folders/folder_tree_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/photo_preview.dart';

/// What the user picked.
sealed class PickedPlace {
  const PickedPlace();
}

/// One album without its subfolders.
final class PickedAlbum extends PickedPlace {
  /// Creates it.
  const PickedAlbum(this.album, this.name);

  /// Which one.
  final AlbumId album;

  /// Its name on the screen.
  final String name;
}

/// A folder with its subfolders.
final class PickedFolder extends PickedPlace {
  /// Creates it.
  const PickedFolder(this.folder);

  /// Which one.
  final PhotoFolder folder;
}

/// A saved album.
final class PickedSavedAlbum extends PickedPlace {
  /// Creates it.
  const PickedSavedAlbum(this.album);

  /// Which one.
  final SavedAlbum album;
}

/// Lets the user choose an album or a folder as a condition (13.1). Returns a [PickedPlace].
class PlacePickerScreen extends StatefulWidget {
  /// Creates the picker.
  const PlacePickerScreen({required this.photos, super.key});

  /// The library.
  final PhotoRepository photos;

  @override
  State<PlacePickerScreen> createState() => _PlacePickerScreenState();
}

class _PlacePickerScreenState extends State<PlacePickerScreen> {
  static final _log = Logger('PlacePickerScreen');

  List<FolderNode>? _volumes;
  List<AlbumId> _albums = const [];
  List<SavedAlbum> _saved = const [];
  bool _hasFailed = false;
  AlbumId? _album;
  FolderNode? _folder;
  SavedAlbum? _savedAlbum;
  bool _isWithSubfolders = false;
  PhotoEntry? _preview;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final (folders, saved) = await (widget.photos.folders(), widget.photos.savedAlbums()).wait;
      final messengers = {for (final folder in folders) ?messengerOf(folder.path)};
      final fixed = [
        for (final album in FixedAlbum.values)
          if (album != FixedAlbum.recycleBin &&
              await widget.photos.countOf(PhotoFilter(album: FixedAlbumId(album))) > 0)
            FixedAlbumId(album),
      ];
      if (!mounted) return;
      final volumes = buildFolderTree(folders);
      setState(() {
        _volumes = volumes;
        _albums = [
          ...fixed,
          for (final messenger in Messenger.values)
            if (messengers.contains(messenger)) MessengerAlbumId(messenger),
        ];
        _saved = [for (final (album, _) in saved) album];
      });
      // The first level is of no use closed.
      if (volumes.firstOrNull case final first?) _chooseFolder(first);
    } on Exception catch (e, s) {
      _log.severe('The folders could not be read', e, s);
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  static String _nameOf(AlbumId album, AppLocalizations texts) => switch (album) {
    FixedAlbumId(:final album) => fixedAlbumName(album, texts),
    MessengerAlbumId(:final messenger) => messenger.title,
    SavedAlbumId(:final name) => name,
    FolderAlbumId(:final folder) => folder.path,
  };

  void _choose({AlbumId? album, FolderNode? folder, SavedAlbum? saved}) {
    setState(() {
      _album = album;
      _folder = folder;
      _savedAlbum = saved;
      _isWithSubfolders = folder != null && folder.total > folder.own;
      _preview = null;
    });
    unawaited(_loadPreview());
  }

  void _chooseFolder(FolderNode node) => _choose(folder: node);

  PhotoFilter? get _filter => switch ((_album, _folder, _savedAlbum)) {
    (final album?, _, _) => PhotoFilter(album: album),
    (_, final node?, _) =>
      _isWithSubfolders
          ? PhotoFilter(place: pathCondition(node.folder))
          : PhotoFilter(album: FolderAlbumId(node.folder)),
    (_, _, final saved?) => saved.filter,
    _ => null,
  };

  /// A photo of the chosen place (FOL-4).
  Future<void> _loadPreview() async {
    final filter = _filter;
    if (filter == null) return;
    try {
      final list = await widget.photos.photos(FilteredPhotos(filter), SortOrder.initial);
      if (mounted && _filter == filter) setState(() => _preview = list.isEmpty ? null : list[0]);
    } on Exception catch (e, s) {
      _log.warning('The preview of a folder could not be read', e, s);
    }
  }

  void _finish(AppLocalizations texts) {
    final PickedPlace? picked = switch ((_album, _folder, _savedAlbum)) {
      (final album?, _, _) => PickedAlbum(album, _nameOf(album, texts)),
      (_, final node?, _) =>
        _isWithSubfolders
            ? PickedFolder(node.folder)
            : PickedAlbum(FolderAlbumId(node.folder), folderNodeName(node, texts)),
      (_, _, final saved?) => PickedSavedAlbum(saved),
      _ => null,
    };
    if (picked != null) Navigator.pop(context, picked);
  }

  Widget _buildTitle(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleSmall)),
  );

  Widget _buildList(List<FolderNode> volumes, AppLocalizations texts) => ListView(
    children: [
      if (_albums.isNotEmpty) _buildTitle(texts.tabAlbums),
      for (final album in _albums)
        ListTile(
          dense: true,
          leading: const Icon(Icons.photo_album_outlined),
          selected: album == _album,
          selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
          title: Text(_nameOf(album, texts), style: Theme.of(context).textTheme.bodyLarge),
          onTap: () => _choose(album: album),
        ),
      _buildTitle(texts.folders),
      FolderRows(
        volumes: volumes,
        chosen: _folder?.folder,
        onChosen: _chooseFolder,
        saved: _saved,
        onSaved: (album) => _choose(saved: album),
      ),
    ],
  );

  Widget _buildChosen(List<FolderNode> volumes, AppLocalizations texts) {
    final (node, preview) = (_folder, _preview);
    final name = switch ((_album, _savedAlbum)) {
      (final album?, _) => _nameOf(album, texts),
      (_, final saved?) => saved.id.name,
      _ => null,
    };
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
        child: Row(
          children: [
            if (preview != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: SizedBox.square(
                  dimension: 64,
                  child: PhotoPreview(photos: widget.photos, entry: preview, side: 64),
                ),
              ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (node != null)
                    FolderPath(
                      way: wayTo(volumes, volume: node.volume, path: node.path),
                      onChosen: _chooseFolder,
                    )
                  else
                    Text(name ?? texts.nothingChosen),
                  if (node != null && node.total > node.own)
                    MergeSemantics(
                      child: InkWell(
                        // Without photos of its own there is no album of this folder alone.
                        onTap: node.own == 0 ? null : () => _setWithSubfolders(value: !_isWithSubfolders),
                        child: Row(
                          children: [
                            Checkbox(
                              value: _isWithSubfolders,
                              onChanged: node.own == 0 ? null : (value) => _setWithSubfolders(value: value ?? false),
                            ),
                            Flexible(child: Text(texts.withSubfolders)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _filter == null ? null : () => _finish(texts), child: Text(texts.ok)),
          ],
        ),
      ),
    );
  }

  void _setWithSubfolders({required bool value}) {
    setState(() => _isWithSubfolders = value);
    unawaited(_loadPreview());
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final volumes = _volumes;
    return Scaffold(
      appBar: AppBar(title: Text(texts.choosePlace)),
      body: SafeArea(
        child: volumes == null
            ? (_hasFailed ? MessageView(icon: Icons.error_outline, text: texts.photosFailed) : const SizedBox.expand())
            : volumes.isEmpty
            ? MessageView(icon: Icons.folder_off_outlined, text: texts.noFolders)
            : Column(
                children: [
                  Expanded(child: _buildList(volumes, texts)),
                  _buildChosen(volumes, texts),
                ],
              ),
      ),
    );
  }
}
