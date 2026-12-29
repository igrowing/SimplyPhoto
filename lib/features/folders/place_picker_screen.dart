import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/folders/folder_preview.dart';
import 'package:simplyphoto/features/folders/folder_tree_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/folder_commands.dart';
import 'package:simplyphoto/shared/message_view.dart';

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
  const PlacePickerScreen({required this.photos, required this.commands, super.key});

  /// The library.
  final PhotoRepository photos;

  /// The commands of a folder.
  final FolderCommands commands;

  @override
  State<PlacePickerScreen> createState() => _PlacePickerScreenState();
}

class _PlacePickerScreenState extends State<PlacePickerScreen> {
  static final _log = Logger('PlacePickerScreen');

  List<FolderNode>? _volumes;
  List<AlbumId> _albums = const [];
  List<SavedAlbum> _saved = const [];
  int _request = 0;
  bool _hasFailed = false;
  AlbumId? _album;
  FolderNode? _folder;
  SavedAlbum? _savedAlbum;
  bool _isWithSubfolders = false;

  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    // The library follows some commands only after a moment.
    _changes = widget.photos.changes.listen((_) => unawaited(_load(chosen: _folder?.folder)));
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  /// With [chosen], that folder is chosen afterwards, or the one above it.
  Future<void> _load({PhotoFolder? chosen}) async {
    final request = ++_request;
    try {
      final (folders, saved) = await (widget.photos.folders(), widget.photos.savedAlbums()).wait;
      final messengers = {for (final folder in folders) ?messengerOf(folder.path)};
      final fixed = [
        for (final album in FixedAlbum.values)
          if (album != FixedAlbum.recycleBin &&
              await widget.photos.countOf(PhotoFilter(album: FixedAlbumId(album))) > 0)
            FixedAlbumId(album),
      ];
      if (!mounted || request != _request) return;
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
      if (chosen == null && (_album != null || _savedAlbum != null)) return;
      final way = chosen == null ? null : wayTo(volumes, volume: chosen.volume, path: chosen.path);
      final node = way?.lastOrNull ?? volumes.firstOrNull;
      final isSame = node != null && node.folder.key == _folder?.folder.key;
      final wasWithSubfolders = _isWithSubfolders;
      _choose(folder: node);
      if (isSame && node.total > node.own && node.own > 0) _setWithSubfolders(value: wasWithSubfolders);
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
    PersonAlbumId() => throw StateError('A person is no place'),
  };

  void _choose({AlbumId? album, FolderNode? folder, SavedAlbum? saved}) {
    setState(() {
      _album = album;
      _folder = folder;
      _savedAlbum = saved;
      _isWithSubfolders = folder != null && folder.total > folder.own;
    });
  }

  void _chooseFolder(FolderNode node) => _choose(folder: node);

  Future<void> _openFolderMenu(FolderNode node) async {
    _chooseFolder(node);
    final changed = await widget.commands.openFolderMenu(
      context,
      node.folder,
      name: folderNodeName(node, AppLocalizations.of(context)),
      filter: PhotoFilter(place: pathCondition(node.folder)),
    );
    if (changed != null && mounted) await _load(chosen: changed);
  }

  Future<void> _openSavedMenu(SavedAlbum album) async {
    _choose(saved: album);
    final (:folder, name: _) = album.id.place;
    if (await widget.commands.openSavedMenu(context, album) && mounted) await _load(chosen: folder);
  }

  PhotoFilter? get _filter => switch ((_album, _folder, _savedAlbum)) {
    (final album?, _, _) => PhotoFilter(album: album),
    (_, final node?, _) =>
      _isWithSubfolders
          ? PhotoFilter(place: pathCondition(node.folder))
          : PhotoFilter(album: FolderAlbumId(node.folder)),
    (_, _, final saved?) => saved.filter,
    _ => null,
  };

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
        onLongPress: (node) => unawaited(_openFolderMenu(node)),
        onLongPressSaved: (album) => unawaited(_openSavedMenu(album)),
      ),
    ],
  );

  Widget _buildChosen(List<FolderNode> volumes, AppLocalizations texts) {
    final node = _folder;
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
            FolderPreview(photos: widget.photos, filter: _filter),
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
            IconButton(
              icon: const Icon(Icons.visibility_outlined),
              tooltip: texts.showIn,
              onPressed: switch (_filter) {
                null => null,
                final filter => () => unawaited(widget.commands.onShowIn(context, filter)),
              },
            ),
            if (node != null || _savedAlbum != null)
              IconButton(
                icon: const Icon(Icons.more_vert),
                tooltip: texts.more,
                onPressed: () => unawaited(switch ((node, _savedAlbum)) {
                  (final node?, _) => _openFolderMenu(node),
                  (_, final saved?) => _openSavedMenu(saved),
                  _ => Future<void>.value(),
                }),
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
