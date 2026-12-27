import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/tags/tag_picker_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/tag_list.dart';

/// Replaces the tags [from] by [to] in [ids], or removes them if [to] is `null`. A long task (TAG-16). Returns whether it
/// was begun.
typedef ChangeTagEverywhere = Future<bool> Function(
  BuildContext context,
  List<PhotoId> ids, {
  required List<String> from,
  required String? to,
});

/// The commands for managing the tag list (12.4).
class TagCommands {
  /// Creates the commands.
  const TagCommands({
    required this.photos,
    required this.list,
    required this.controller,
    required this.changeEverywhere,
    required this.onShowIn,
  });

  static final _log = Logger('TagCommands');

  /// Finds photos with a tag.
  final PhotoRepository photos;

  /// The list to change.
  final TagList list;

  /// State of the picker.
  final TagPickerController controller;

  /// Changes a tag in all photos.
  final ChangeTagEverywhere changeEverywhere;

  /// Shows the photos with a tag in another view (13.5).
  final Future<void> Function(BuildContext context, PhotoFilter filter) onShowIn;

  /// Runs [work] and tells the user if it fails.
  Future<bool> _try(BuildContext context, Future<void> Function() work) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    try {
      await work();
      return true;
    } on Exception catch (e, s) {
      _log.severe('The tag list could not be changed', e, s);
      messenger.showSnackBar(SnackBar(content: Text(texts.tagsNotSaved)));
      return false;
    }
  }

  /// Opens the menu of the tag at [path].
  Future<void> openMenu(BuildContext context, String path) async {
    final texts = AppLocalizations.of(context);
    final isListed = list.tree.find(path) != null;
    final cut = controller.cut;
    final canPaste = cut != null && isListed && !(cut.isCut && TagTree.isIn(path, cut.path));
    Widget item(IconData icon, String title, VoidCallback action) => Builder(
      builder: (context) =>
          ListTile(leading: Icon(icon), title: Text(title), onTap: () => Navigator.pop(context, action)),
    );

    final chosen = await showMenuSheet<VoidCallback>(
      context,
      title: path.replaceAll('/', ' › '),
      children: [
        if (isListed) item(Icons.add, texts.newTagBelow, () => unawaited(create(context, parent: path))),
        item(
          Icons.visibility_outlined,
          texts.showIn,
          () => unawaited(onShowIn(context, PhotoFilter(withTags: [TagTree.nameOf(path)]))),
        ),
        item(Icons.drive_file_rename_outline, texts.rename, () => unawaited(_rename(context, path))),
        item(Icons.delete_outline, texts.delete, () => unawaited(_delete(context, path))),
        if (isListed) ...[
          item(Icons.content_cut, texts.cut, () => controller.cut = (path: path, isCut: true)),
          item(Icons.content_copy, texts.copy, () => controller.cut = (path: path, isCut: false)),
        ],
        if (canPaste)
          item(
            Icons.content_paste,
            texts.pasteTag(TagTree.nameOf(cut.path)),
            () => unawaited(_paste(context, cut, path)),
          ),
        if (cut != null && isListed && TagTree.parentOf(cut.path) != null)
          item(
            Icons.vertical_align_top,
            texts.pasteTagAtTop(TagTree.nameOf(cut.path)),
            () => unawaited(_paste(context, cut, null)),
          ),
      ],
    );
    if (chosen != null && context.mounted) chosen();
  }

  /// Creates and bookmarks tags. Returns their places, or `null` if the user gave up.
  Future<List<String>?> create(BuildContext context, {String? parent, String initial = ''}) async {
    final texts = AppLocalizations.of(context);
    final paths = await showDialog<List<String>>(
      context: context,
      builder: (context) => _TextDialog<List<String>>(
        title: parent == null ? texts.newTag : texts.newTagIn(parent.replaceAll('/', ' › ')),
        hint: texts.newTagHint,
        initial: initial,
        action: texts.create,
        parse: (text) => TagTree.parseNew(text, parent: parent),
      ),
    );
    if (paths == null || !context.mounted) return null;
    final isDone = await _try(context, () async {
      final tree = list.tree.adding(paths);
      await list.setTree(tree);
      await list.setBookmarks({...list.bookmarks, for (final path in paths) ?tree.find(path)});
    });
    return isDone ? paths : null;
  }

  Future<void> _paste(BuildContext context, CutTag cut, String? parent) => _try(context, () async {
    if (cut.isCut) {
      await list.move(cut.path, [?parent, TagTree.nameOf(cut.path)].join('/'));
      controller.cut = null;
    } else {
      await list.setTree(list.tree.copying(cut.path, parent: parent));
    }
  });

  Future<void> _rename(BuildContext context, String path) async {
    final texts = AppLocalizations.of(context);
    final name = TagTree.nameOf(path);
    final ids = await photos.photosWithTag(name);
    if (!context.mounted) return;
    var isEverywhere = ids.isNotEmpty;
    final renamed = await showDialog<String>(
      context: context,
      builder: (context) => _TextDialog<String>(
        title: texts.renameTag(name),
        hint: texts.renameTagHint,
        initial: name,
        action: texts.rename,
        parse: (text) => switch (TagTree.parseNew(text, parent: text.contains('/') ? null : TagTree.parentOf(path))) {
          [final one] => one,
          _ => null,
        },
        options: [if (ids.isNotEmpty) (texts.alsoInPhotos(ids.length), isEverywhere, (value) => isEverywhere = value)],
      ),
    );
    if (renamed == null || renamed == path || !context.mounted) return;
    final to = TagTree.nameOf(renamed);
    if (isEverywhere && to != name) {
      if (!await changeEverywhere(context, ids, from: [name], to: to)) return;
      controller.renamed(name, to);
    }
    if (!context.mounted || list.tree.find(path) == null) return;
    await _try(context, () => list.move(path, renamed));
  }

  Future<void> _delete(BuildContext context, String path) async {
    final texts = AppLocalizations.of(context);
    final name = TagTree.nameOf(path);
    final below = list.tree.below(path);
    final ids = await photos.photosWithTag(name);
    final withBelow = {...ids};
    for (final other in below) {
      withBelow.addAll(await photos.photosWithTag(TagTree.nameOf(other)));
    }
    if (!context.mounted) return;
    final choice = await showDialog<({bool withChildren, bool isEverywhere})>(
      context: context,
      builder: (context) => _DeleteDialog(
        title: texts.deleteTag(name),
        children: [for (final other in below) TagTree.nameOf(other)],
        photos: ids.length,
        photosWithChildren: withBelow.length,
      ),
    );
    if (choice == null || !context.mounted) return;
    final (:withChildren, :isEverywhere) = choice;
    final names = [
      name,
      if (withChildren)
        for (final other in below) TagTree.nameOf(other),
    ];
    if (isEverywhere) {
      final from = withChildren ? withBelow.toList() : ids;
      if (!await changeEverywhere(context, from, from: names, to: null)) return;
      for (final gone in names) {
        controller.renamed(gone, null);
      }
    }
    if (!context.mounted || list.tree.find(path) == null) return;
    await _try(context, () => list.setTree(list.tree.removing(path, withChildren: withChildren)));
  }
}

/// Asks for a text until [parse] accepts it.
class _TextDialog<T extends Object> extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.hint,
    required this.initial,
    required this.action,
    required this.parse,
    this.options = const [],
  });

  final String title;
  final String hint;
  final String initial;
  final String action;
  final T? Function(String text) parse;

  /// Check boxes: label, first value, what happens on a change.
  final List<(String, bool, ValueChanged<bool>)> options;

  @override
  State<_TextDialog<T>> createState() => _TextDialogState<T>();
}

class _TextDialogState<T extends Object> extends State<_TextDialog<T>> {
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initial,
      selection: TextSelection(baseOffset: 0, extentOffset: widget.initial.length),
    ),
  );
  late final _options = [for (final (_, value, _) in widget.options) value];
  bool _isRefused = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = widget.parse(_text.text);
    if (parsed == null) return setState(() => _isRefused = true);
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              helperText: widget.hint,
              helperMaxLines: 4,
              errorMaxLines: 4,
              errorText: _isRefused ? texts.tagNotAllowed : null,
            ),
            onChanged: (_) {
              if (_isRefused) setState(() => _isRefused = false);
            },
            onSubmitted: (_) => _submit(),
          ),
          for (final (i, (label, _, onChanged)) in widget.options.indexed)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(label),
              value: _options[i],
              onChanged: (value) {
                setState(() => _options[i] = value ?? false);
                onChanged(value ?? false);
              },
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        FilledButton(onPressed: _submit, child: Text(widget.action)),
      ],
    );
  }
}

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({
    required this.title,
    required this.children,
    required this.photos,
    required this.photosWithChildren,
  });

  final String title;
  final List<String> children;
  final int photos;
  final int photosWithChildren;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _withChildren = false;
  bool _isEverywhere = false;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final photos = _withChildren ? widget.photosWithChildren : widget.photos;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(photos > 0 && !_isEverywhere ? texts.tagStaysInPhotos : texts.tagLeavesList),
          if (widget.children.isNotEmpty)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(texts.alsoTagsBelow(widget.children.join(', '))),
              value: _withChildren,
              onChanged: (value) => setState(() => _withChildren = value ?? false),
            ),
          if (photos > 0)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(texts.alsoFromPhotos(photos)),
              value: _isEverywhere,
              onChanged: (value) => setState(() => _isEverywhere = value ?? false),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (withChildren: _withChildren, isEverywhere: _isEverywhere && photos > 0)),
          child: Text(texts.delete),
        ),
      ],
    );
  }
}
