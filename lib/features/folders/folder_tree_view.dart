import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The name of a folder in the tree.
String folderNodeName(FolderNode node, AppLocalizations texts) {
  if (node.path.isNotEmpty) return node.name;
  return node.folder.isInternal ? texts.internalStorage : '${texts.memoryCard} ${node.volume}';
}

/// The rows of a tree of folders. Only the way to the chosen one is open (FOL-2).
class FolderRows extends StatelessWidget {
  /// Creates the rows.
  const FolderRows({
    required this.volumes,
    required this.chosen,
    required this.onChosen,
    this.saved = const [],
    this.onSaved,
    this.onLongPress,
    this.onLongPressSaved,
    this.marks = const {},
    super.key,
  });

  /// The tree.
  final List<FolderNode> volumes;

  /// The chosen folder.
  final PhotoFolder? chosen;

  /// Called with the folder the user tapped, and with the one above if it was chosen already.
  final ValueChanged<FolderNode> onChosen;

  /// Saved albums, each shown in its folder.
  final List<SavedAlbum> saved;

  /// Called with the saved album the user tapped.
  final ValueChanged<SavedAlbum>? onSaved;

  /// Opens the menu of a folder (13.2).
  final ValueChanged<FolderNode>? onLongPress;

  /// Opens the menu of a saved album.
  final ValueChanged<SavedAlbum>? onLongPressSaved;

  /// Folders whose photos are not shown, by [PhotoFolder.key] (FOL-6).
  final Map<String, FolderMark> marks;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final numbers = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag());
    final chosen = this.chosen;
    final way = chosen == null ? const <FolderNode>[] : wayTo(volumes, volume: chosen.volume, path: chosen.path);
    final rows = <Widget>[];

    void add(FolderNode node, int depth) {
      final isOpen = way.contains(node);
      final here = [
        for (final album in saved)
          if (_folderOf(album.id) == node.folder.key) album,
      ];
      final hasMore = node.children.isNotEmpty || here.isNotEmpty;
      final isChosen = node.folder.key == chosen?.key;
      final mark = switch (marks[node.folder.key]) {
        FolderMark.hides => texts.folderHides,
        FolderMark.hidden => texts.folderHidden,
        FolderMark.visible || null => null,
      };
      rows.add(
        ListTile(
          dense: true,
          selected: isChosen,
          selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
          contentPadding: EdgeInsetsDirectional.only(start: 16.0 + depth * 20, end: 16),
          leading: Icon(
            mark != null ? Icons.folder_off_outlined : (isOpen ? Icons.folder_open_outlined : Icons.folder_outlined),
          ),
          subtitle: mark == null ? null : Text(mark),
          title: Text(folderNodeName(node, texts), style: Theme.of(context).textTheme.bodyLarge),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(numbers.format(node.total)),
              SizedBox(width: 28, child: hasMore ? Icon(isOpen ? Icons.expand_less : Icons.expand_more) : null),
            ],
          ),
          onTap: () => onChosen(node),
          onLongPress: onLongPress == null ? null : () => onLongPress?.call(node),
        ),
      );
      if (!isOpen) return;
      for (final album in here) {
        rows.add(
          ListTile(
            dense: true,
            contentPadding: EdgeInsetsDirectional.only(start: 36.0 + depth * 20, end: 16),
            leading: const Icon(Icons.bookmark_outline),
            title: Text(album.id.name, style: Theme.of(context).textTheme.bodyLarge),
            onTap: () => onSaved?.call(album),
            onLongPress: onLongPressSaved == null ? null : () => onLongPressSaved?.call(album),
          ),
        );
      }
      for (final child in node.children) {
        add(child, depth + 1);
      }
    }

    for (final volume in volumes) {
      add(volume, 0);
    }
    return Column(children: rows);
  }

  static String _folderOf(SavedAlbumId id) {
    final end = id.path.lastIndexOf('/');
    return PhotoFolder(volume: id.volume, path: end < 0 ? '' : id.path.substring(0, end), count: 0).key;
  }
}

/// The path of the chosen folder as a row of buttons, each of which goes up (FOL-3).
class FolderPath extends StatefulWidget {
  /// Creates the row.
  const FolderPath({required this.way, required this.onChosen, super.key});

  /// From the volume down to the chosen folder.
  final List<FolderNode> way;

  /// Called with the folder the user tapped.
  final ValueChanged<FolderNode> onChosen;

  @override
  State<FolderPath> createState() => _FolderPathState();
}

class _FolderPathState extends State<FolderPath> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _showEnd();
  }

  @override
  void didUpdateWidget(FolderPath old) {
    super.didUpdateWidget(old);
    if (old.way.lastOrNull != widget.way.lastOrNull) _showEnd();
  }

  /// Moves to the end, which also shows that the row scrolls.
  void _showEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    unawaited(
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      ),
    );
  });

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (index, node) in widget.way.indexed) ...[
            if (index > 0) const Text('/'),
            TextButton(onPressed: () => widget.onChosen(node), child: Text(folderNodeName(node, texts))),
          ],
        ],
      ),
    );
  }
}
