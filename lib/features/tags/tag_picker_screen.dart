import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/tags/tag_commands.dart';
import 'package:simplyphoto/features/tags/tag_picker_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/tag_list.dart';

/// Lets the user choose tags for photos, or a single tag (12.3).
///
/// For photos it returns a [TagChoice], for a single tag (TAG-17) a [String], and `null` if the user gave up.
class TagPickerScreen extends StatefulWidget {
  /// Creates the picker for [ids], whose tags are to be changed.
  const TagPickerScreen.forPhotos({
    required this.photos,
    required this.list,
    required this.changeEverywhere,
    required this.onShowIn,
    required this.ids,
    this.note,
    super.key,
  }) : current = null,
       isSingle = false;

  /// Creates the picker for a text field that holds the tags [current].
  const TagPickerScreen.forText({
    required this.photos,
    required this.list,
    required this.changeEverywhere,
    required this.onShowIn,
    required List<String> this.current,
    super.key,
  }) : ids = const [],
       note = null,
       isSingle = false;

  /// Creates the picker for one tag.
  const TagPickerScreen.single({
    required this.photos,
    required this.list,
    required this.changeEverywhere,
    required this.onShowIn,
    super.key,
  }) : ids = const [],
       current = null,
       note = null,
       isSingle = true;

  /// The library.
  final PhotoRepository photos;

  /// The tags to choose from.
  final TagList list;

  /// Changes a tag in all photos.
  final ChangeTagEverywhere changeEverywhere;

  /// Shows the photos with a tag in another view (13.5).
  final Future<void> Function(BuildContext context, PhotoFilter filter) onShowIn;

  /// The photos.
  final List<PhotoId> ids;

  /// Tags to begin with, instead of those of [ids].
  final List<String>? current;

  /// A line for the user about these photos.
  final String? note;

  /// Whether one tap chooses a tag.
  final bool isSingle;

  @override
  State<TagPickerScreen> createState() => _TagPickerScreenState();
}

class _TagPickerScreenState extends State<TagPickerScreen> {
  static final _log = Logger('TagPickerScreen');

  TagPickerController? _controller;
  late final _filter = TextEditingController();
  bool _hasFailed = false;
  bool _isStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isStarted) return;
    _isStarted = true;
    unawaited(_load(AppLocalizations.of(context)));
  }

  Future<void> _load(AppLocalizations texts) async {
    final Map<String, int> counts;
    try {
      final current = widget.current;
      counts = current != null
          ? {for (final tag in current) tag: 1}
          : widget.ids.isEmpty
          ? const {}
          : await widget.photos.tagCounts(ids: widget.ids);
      await widget.list.open(
        startGroups: [texts.tagActivities, texts.tagPeople, texts.tagPlaces, texts.tagThemes, texts.tagProjects],
        unsorted: texts.tagUnsorted,
      );
    } on Exception catch (e, s) {
      _log.severe('The tags could not be read', e, s);
      if (mounted) setState(() => _hasFailed = true);
      return;
    }
    if (!mounted) return;
    _filter.text = widget.list.filter;
    setState(() {
      _controller = TagPickerController(
        list: widget.list,
        counts: counts,
        total: widget.current == null ? widget.ids.length : 1,
      );
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _finish() {
    if (_controller case final controller?) Navigator.pop<Object>(context, controller.choice);
  }

  TagCommands _commands(TagPickerController controller) => TagCommands(
    photos: widget.photos,
    list: widget.list,
    controller: controller,
    changeEverywhere: widget.changeEverywhere,
    onShowIn: widget.onShowIn,
  );

  /// Creates the tag typed in the filter, for these photos (TAG-15).
  Future<void> _createTyped(TagPickerController controller) async {
    final created = await _commands(controller).create(context, initial: controller.filter.trim());
    if (created == null || !mounted) return;
    if (widget.isSingle) return Navigator.pop<Object>(context, TagTree.nameOf(created.first));
    for (final path in created) {
      if (controller.decisionOf(TagTree.nameOf(path)) == null) controller.decide(path, TagDecision.add);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isSingle ? texts.chooseTag : texts.setTags),
        actions: [
          if (controller != null)
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: texts.newTag,
              onPressed: () => unawaited(_commands(controller).create(context)),
            ),
        ],
      ),
      body: SafeArea(
        child: controller == null
            ? (_hasFailed ? MessageView(icon: Icons.error_outline, text: texts.tagsFailed) : const SizedBox.expand())
            : ListenableBuilder(
                listenable: controller,
                builder: (context, _) => Column(
                  children: [
                    Expanded(child: _buildList(context, controller)),
                    if (!widget.isSingle) _buildButtons(texts),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildButtons(AppLocalizations texts) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      children: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        FilledButton(onPressed: _finish, child: Text(texts.ok)),
      ],
    ),
  );

  Widget _buildList(BuildContext context, TagPickerController controller) {
    final texts = AppLocalizations.of(context);
    final shown = controller.shown;
    return CustomScrollView(
      slivers: [
        // Scrolls with the list, so that a low screen keeps room for the tags.
        SliverToBoxAdapter(
          child: Column(
            children: [
              if (widget.note case final note?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(note, style: Theme.of(context).textTheme.bodySmall),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _filter,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.filter_list),
                          labelText: texts.filterTags,
                          suffixIcon: controller.filter.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear),
                                  tooltip: texts.clear,
                                  onPressed: () {
                                    _filter.clear();
                                    unawaited(controller.setFilter(''));
                                  },
                                ),
                        ),
                        onChanged: (text) => unawaited(controller.setFilter(text)),
                      ),
                    ),
                    IconButton(
                      isSelected: controller.showsBookmarkedOnly,
                      icon: const Icon(Icons.bookmarks_outlined),
                      selectedIcon: const Icon(Icons.bookmarks),
                      tooltip: texts.bookmarkedOnly,
                      onPressed: () => unawaited(controller.setBookmarkedOnly(value: !controller.showsBookmarkedOnly)),
                    ),
                  ],
                ),
              ),
              if (!controller.hasMatch)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(texts.noTagMatches(controller.filter.trim()), textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: () => unawaited(_createTyped(controller)),
                        child: Text(texts.createTag(controller.filter.trim())),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: shown.length,
          itemBuilder: (context, index) => _TagRow(
            key: ValueKey(shown[index]),
            path: shown[index],
            controller: controller,
            isSingle: widget.isSingle,
            onTap: widget.isSingle
                ? () => Navigator.pop<Object>(context, TagTree.nameOf(shown[index]))
                : () => unawaited(_commands(controller).openMenu(context, shown[index])),
            onLongPress: () => unawaited(_commands(controller).openMenu(context, shown[index])),
          ),
        ),
      ],
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({
    required this.path,
    required this.controller,
    required this.isSingle,
    required this.onTap,
    required this.onLongPress,
    super.key,
  });

  final String path;
  final TagPickerController controller;
  final bool isSingle;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = TagTree.nameOf(path);
    final parent = TagTree.parentOf(path);
    final presence = isSingle ? TagPresence.none : controller.presenceOf(name);
    final decision = controller.decisionOf(name);
    final willHave = switch (decision) {
      TagDecision.add => true,
      TagDecision.remove => false,
      null => presence != TagPresence.none,
    };
    final isBookmarked = controller.isBookmarked(path);
    final state = switch (presence) {
      TagPresence.none => null,
      TagPresence.all when controller.total == 1 => texts.tagOnPhoto,
      TagPresence.all => texts.tagOnAll(controller.total),
      TagPresence.some => texts.tagOnSome(controller.countOf(name), controller.total),
    };
    Widget button(TagDecision own, IconData icon, IconData onIcon, String label, Color color) {
      final isOn = decision == own;
      final isPossible = controller.canDecide(name, own);
      return _RowButton(
        icon: isOn ? onIcon : icon,
        color: isOn ? color : null,
        label: label,
        isOn: isOn,
        onTap: isPossible ? () => controller.decide(path, own) : null,
        onLongPress: () => controller.decide(path, own, withParents: true),
      );
    }

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (parent != null)
                      Text(
                        parent.replaceAll('/', ' › '),
                        style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    Text(
                      name,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: willHave ? FontWeight.w600 : null,
                        color: willHave ? colors.primary : null,
                        decoration: decision == TagDecision.remove ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    if (state != null)
                      Row(
                        children: [
                          Icon(
                            presence == TagPresence.all ? Icons.check_circle : Icons.incomplete_circle,
                            size: 14,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(child: Text(state, style: theme.textTheme.labelSmall)),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            if (!isSingle) ...[
              button(TagDecision.add, Icons.add_circle_outline, Icons.add_circle, texts.addTag, colors.primary),
              button(
                TagDecision.remove,
                Icons.remove_circle_outline,
                Icons.remove_circle,
                texts.removeTag,
                colors.error,
              ),
            ],
            _RowButton(
              icon: isBookmarked ? Icons.bookmark : Icons.bookmark_border,
              color: isBookmarked ? colors.primary : null,
              label: texts.bookmarkTag,
              isOn: isBookmarked,
              onTap: () => unawaited(controller.toggleBookmark(path)),
              onLongPress: () => unawaited(controller.toggleBookmark(path, withParents: true)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small switch in a row. A tooltip would take the long press (TAG-11).
class _RowButton extends StatelessWidget {
  const _RowButton({
    required this.icon,
    required this.color,
    required this.label,
    required this.isOn,
    required this.onTap,
    required this.onLongPress,
  });

  final IconData icon;
  final Color? color;
  final String label;
  final bool isOn;
  final VoidCallback? onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      toggled: isOn,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: InkResponse(
        radius: 22,
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox.square(
          dimension: 44,
          child: Icon(icon, color: color ?? colors.onSurfaceVariant.withValues(alpha: onTap == null ? 0.3 : 1)),
        ),
      ),
    );
  }
}
