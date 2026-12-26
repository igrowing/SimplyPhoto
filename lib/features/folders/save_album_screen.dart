import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/folders/folder_tree_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// Asks for the name of a new saved album and the folder for its file (ALB-1, FOL-12). Returns its name after it was
/// saved.
class SaveAlbumScreen extends StatefulWidget {
  /// Creates the screen.
  const SaveAlbumScreen({
    required this.photos,
    required this.folder,
    required this.name,
    required this.onSave,
    super.key,
  });

  /// The library.
  final PhotoRepository photos;

  /// The folder offered first.
  final PhotoFolder folder;

  /// The name offered first.
  final String name;

  /// Saves the album. Throws a [FolderException].
  final Future<void> Function(PhotoFolder folder, String name) onSave;

  @override
  State<SaveAlbumScreen> createState() => _SaveAlbumScreenState();
}

class _SaveAlbumScreenState extends State<SaveAlbumScreen> {
  static final _log = Logger('SaveAlbumScreen');

  late final _name = TextEditingController(text: widget.name)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);
  late PhotoFolder _folder = widget.folder;
  final _focus = FocusNode();
  List<FolderNode>? _volumes;
  bool _hasFailed = false;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final folders = await widget.photos.folders();
      // The offered folder may have no photos.
      if (mounted) setState(() => _volumes = buildFolderTree([...folders, _withoutPhotos(widget.folder)]));
    } on Exception catch (e, s) {
      _log.severe('The folders could not be read', e, s);
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  static PhotoFolder _withoutPhotos(PhotoFolder folder) =>
      PhotoFolder(volume: folder.volume, path: folder.path, count: 0);

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<bool> _askToReplace(String name, AppLocalizations texts) async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(texts.replaceAlbum(name)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.replace)),
        ],
      ),
    );
    return agreed ?? false;
  }

  Future<void> _save(AppLocalizations texts) async {
    final name = _name.text.trim();
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      if (await widget.photos.hasSavedAlbum(_folder, name)) {
        if (!mounted) return;
        if (!await _askToReplace(name, texts)) {
          // Another name (ALB-2).
          _focus.requestFocus();
          return;
        }
      }
      await widget.onSave(_folder, name);
      if (mounted) Navigator.pop(context, name);
    } on FolderException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = switch (e.problem) {
          FolderProblem.name => texts.nameNotAllowed,
          FolderProblem.exists => texts.nameExists,
          FolderProblem.failed => texts.folderFailed,
        };
      });
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final volumes = _volumes;
    return Scaffold(
      appBar: AppBar(title: Text(texts.saveAsAlbum)),
      body: SafeArea(
        child: volumes == null
            ? (_hasFailed ? MessageView(icon: Icons.error_outline, text: texts.photosFailed) : const SizedBox.expand())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    children: [
                      Expanded(
                        child: ListView(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                              child: TextField(
                                controller: _name,
                                focusNode: _focus,
                                decoration: InputDecoration(
                                  labelText: texts.albumName,
                                  errorText: _error,
                                  errorMaxLines: 3,
                                ),
                                onChanged: (_) => setState(() => _error = null),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                              child: Text(texts.chooseSaveFolder, style: Theme.of(context).textTheme.titleSmall),
                            ),
                            FolderRows(
                              volumes: volumes,
                              chosen: _folder,
                              onChosen: (node) => setState(() => _folder = node.folder),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: FolderPath(
                                way: wayTo(volumes, volume: _folder.volume, path: _folder.path),
                                onChosen: (node) => setState(() => _folder = node.folder),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: _isSaving || _name.text.trim().isEmpty ? null : () => unawaited(_save(texts)),
                              child: Text(texts.ok),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
