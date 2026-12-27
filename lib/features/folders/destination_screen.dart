import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/folders/folder_preview.dart';
import 'package:simplyphoto/features/folders/folder_tree_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/folder_commands.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/name_dialog.dart';

/// Lets the user choose the folder photos are copied or moved to (13.3). Returns a [PhotoFolder].
class DestinationScreen extends StatefulWidget {
  /// Creates the screen.
  const DestinationScreen({
    required this.photos,
    required this.commands,
    required this.title,
    required this.folder,
    super.key,
  });

  /// The library.
  final PhotoRepository photos;

  /// The commands of a folder.
  final FolderCommands commands;

  /// Names the purpose (FOL-1).
  final String title;

  /// The folder offered first (FOL-10).
  final PhotoFolder folder;

  @override
  State<DestinationScreen> createState() => _DestinationScreenState();
}

class _DestinationScreenState extends State<DestinationScreen> {
  static final _log = Logger('DestinationScreen');

  late PhotoFolder _folder = widget.folder;
  List<FolderNode>? _volumes;
  Map<String, FolderMark> _marks = const {};
  StreamSubscription<void>? _changes;
  int _request = 0;
  bool _hasFailed = false;
  bool _isBusy = false;
  bool _isRefused = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    try {
      final found = await widget.photos.deviceFolders();
      if (!mounted || request != _request) return;
      final volumes = buildFolderTree([for (final folder in found) folder.folder]);
      setState(() {
        _volumes = volumes;
        _marks = {for (final DeviceFolder(:folder, :mark) in found) folder.key: mark};
        // The folder may be gone. Then the one above it is offered.
        final way = wayTo(volumes, volume: _folder.volume, path: _folder.path);
        if (way.lastOrNull ?? volumes.firstOrNull case final node?) _folder = node.folder;
      });
    } on Exception catch (e, s) {
      _log.severe('The folders of the device could not be read', e, s);
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  void _choose(PhotoFolder folder) => setState(() {
    _folder = folder;
    _isRefused = false;
  });

  Future<void> _openMenu(FolderNode node) async {
    _choose(node.folder);
    final changed = await widget.commands.openFolderMenu(
      context,
      node.folder,
      name: folderNodeName(node, AppLocalizations.of(context)),
      filter: PhotoFilter(place: pathCondition(node.folder)),
      mark: _marks[node.folder.key] ?? FolderMark.visible,
    );
    if (changed == null || !mounted) return;
    // The library follows some commands only after a moment.
    _changes ??= widget.photos.changes.listen((_) => unawaited(_load()));
    _choose(changed);
    await _load();
  }

  Future<void> _create(AppLocalizations texts) => showNameDialog(
    context,
    title: texts.createFolder,
    action: texts.create,
    initial: texts.newFolder,
    submit: (name) async {
      final created = await widget.photos.createFolder(name.trim(), parent: _folder);
      if (!mounted) return;
      _choose(created);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texts.folderCreated(name.trim()))));
      await _load();
    },
  );

  /// Refuses a folder that cannot be written to (FOL-11).
  Future<void> _finish() async {
    setState(() => _isBusy = true);
    final folder = _folder;
    FailureReason? reason;
    try {
      reason = await widget.photos.checkFolder(folder);
    } on Exception catch (e, s) {
      _log.severe('A folder could not be checked', e, s);
      reason = FailureReason.other;
    }
    if (!mounted) return;
    if (reason == null) return Navigator.pop(context, folder);
    setState(() {
      _isBusy = false;
      _isRefused = true;
    });
  }

  Widget _buildNote(AppLocalizations texts) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final isHidden = switch (_marks[_folder.key]) {
      FolderMark.hides || FolderMark.hidden => true,
      FolderMark.visible || null => false,
    };
    if (!_isRefused && !isHidden) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Semantics(
        liveRegion: true,
        child: Text(
          _isRefused ? texts.folderRefused : texts.destinationHidden,
          style: textTheme.bodyMedium?.copyWith(color: _isRefused ? colorScheme.error : colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _buildChosen(List<FolderNode> volumes, AppLocalizations texts) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildNote(texts),
          Row(
            children: [
              FolderPreview(
                photos: widget.photos,
                filter: PhotoFilter(album: FolderAlbumId(_folder)),
              ),
              Expanded(
                child: FolderPath(
                  way: wayTo(volumes, volume: _folder.volume, path: _folder.path),
                  onChosen: (node) => _choose(node.folder),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.more_vert),
                tooltip: texts.more,
                onPressed: switch (wayTo(volumes, volume: _folder.volume, path: _folder.path).lastOrNull) {
                  final node? when !_isBusy => () => unawaited(_openMenu(node)),
                  _ => null,
                },
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _isBusy ? null : () => unawaited(_finish()), child: Text(texts.ok)),
            ],
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final volumes = _volumes;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (volumes != null)
            IconButton(
              tooltip: texts.createFolder,
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: _isBusy ? null : () => unawaited(_create(texts)),
            ),
        ],
      ),
      body: SafeArea(
        child: volumes == null
            ? (_hasFailed
                  ? MessageView(icon: Icons.error_outline, text: texts.photosFailed)
                  : const Center(child: CircularProgressIndicator()))
            : Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      child: FolderRows(
                        volumes: volumes,
                        chosen: _folder,
                        marks: _marks,
                        onChosen: (node) => _choose(node.folder),
                        onLongPress: (node) => unawaited(_openMenu(node)),
                      ),
                    ),
                  ),
                  _buildChosen(volumes, texts),
                ],
              ),
      ),
    );
  }
}
