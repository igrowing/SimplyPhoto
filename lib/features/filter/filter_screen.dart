import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/filter/filter_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/history_field.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';

/// What the user chose for "Path or album".
sealed class PlaceChoice {
  const PlaceChoice();
}

/// One album (FIL-10).
final class ChosenAlbum extends PlaceChoice {
  /// Creates the choice of [album], called [name] on the screen.
  const ChosenAlbum(this.album, this.name);

  /// Which one.
  final AlbumId album;

  /// Its name.
  final String name;
}

/// A folder with everything below it.
final class ChosenPath extends PlaceChoice {
  /// Creates the choice.
  const ChosenPath(this.path);

  /// The path as the field takes it.
  final String path;
}

/// A saved album, whose conditions are loaded (ALB-4).
final class ChosenFilter extends PlaceChoice {
  /// Creates the choice.
  const ChosenFilter(this.filter);

  /// Its conditions.
  final PhotoFilter filter;
}

/// Conditions for the photos to show (14.1). Returns the [PhotoFilter], an empty one to end filtering, and `null` if
/// the user went back.
class FilterScreen extends StatefulWidget {
  /// Creates the screen.
  const FilterScreen({
    required this.photos,
    required this.histories,
    required this.showsVideos,
    required this.pickPlace,
    required this.pickDays,
    required this.pickTag,
    required this.pickArea,
    required this.onShowInMap,
    required this.onSave,
    required this.onSettings,
    required this.onAbout,
    this.initial = const PhotoFilter(),
    super.key,
  });

  /// The library.
  final PhotoRepository photos;

  /// Values entered before.
  final InputHistories histories;

  /// Whether the app shows videos (VID-7).
  final bool showsVideos;

  /// The conditions in use (FIL-11).
  final PhotoFilter initial;

  /// Lets the user choose an album or folder.
  final Future<PlaceChoice?> Function(BuildContext context) pickPlace;

  /// Lets the user choose a year, month or day (FOL-13).
  final Future<DayRange?> Function(BuildContext context, {required bool byTaken}) pickDays;

  /// Lets the user choose a tag (TAG-17).
  final Future<String?> Function(BuildContext context) pickTag;

  /// Lets the user choose an area on a map that opens at the given one.
  final Future<PhotoArea?> Function(BuildContext context, PhotoArea area) pickArea;

  /// Shows the photos that fit on a map (FIL-6). `null` if a map is open already.
  final void Function(BuildContext context, PhotoFilter filter)? onShowInMap;

  /// Saves the conditions as an album (ALB-1).
  final Future<void> Function(BuildContext context, PhotoFilter filter) onSave;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  @override
  State<FilterScreen> createState() => _FilterScreenState();
}

class _FilterScreenState extends State<FilterScreen> {
  FilterController? _controller;
  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final texts = AppLocalizations.of(context);
    _controller ??= FilterController(
      photos: widget.photos,
      initial: widget.initial,
      fixedNames: {for (final album in FixedAlbum.values) fixedAlbumName(album, texts).toLowerCase(): album},
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The conditions, or `null` after telling what is wrong. The entered values are remembered.
  PhotoFilter? _check(FilterController controller) {
    final filter = controller.finish();
    if (filter == null) return null;
    for (final field in FilterField.values) {
      unawaited(widget.histories.add('filter.${field.name}', controller.text(field)));
    }
    return filter;
  }

  void _finish(FilterController controller) {
    final filter = _check(controller);
    if (filter != null) Navigator.pop(context, filter);
  }

  Future<void> _openMenu(FilterController controller) async {
    final texts = AppLocalizations.of(context);
    Widget item(IconData icon, String title, VoidCallback? action) => Builder(
      builder: (context) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        enabled: action != null,
        onTap: () => Navigator.pop(context, action),
      ),
    );

    final chosen = await showMenuSheet<VoidCallback>(
      context,
      children: [
        item(Icons.bookmark_add_outlined, texts.saveAsAlbum, () {
          final filter = _check(controller);
          if (filter != null) unawaited(widget.onSave(context, filter));
        }),
        if (widget.onShowInMap case final show?)
          item(Icons.location_on_outlined, texts.showInMap, () {
            final filter = _check(controller);
            if (filter != null) show(context, filter);
          }),
        item(Icons.settings_outlined, texts.settings, widget.onSettings),
        item(Icons.help_outline, texts.about, widget.onAbout),
      ],
    );
    if (mounted) chosen?.call();
  }

  Future<void> _pickPlace(FilterController controller) async {
    switch (await widget.pickPlace(context)) {
      case ChosenAlbum(:final album, :final name):
        controller.setAlbum(album, name);
      case ChosenPath(:final path):
        controller.setPath(path);
      case ChosenFilter(:final filter):
        controller.load(filter);
      case null:
    }
  }

  Future<void> _pickTag(FilterController controller, FilterField field) async {
    final tag = await widget.pickTag(context);
    if (tag != null && mounted) controller.addTag(field, tag);
  }

  Future<void> _pickDays(FilterController controller, FilterField from, FilterField to) async {
    final range = await widget.pickDays(context, byTaken: from == FilterField.takenFrom);
    if (range != null && mounted) controller.setDays(from, to, range);
  }

  Future<void> _pickArea(FilterController controller) async {
    final area = await widget.pickArea(context, controller.area);
    if (area != null && mounted) controller.setArea(area);
  }

  static String _label(FilterField field, AppLocalizations texts) => switch (field) {
    FilterField.place => texts.filterPlace,
    FilterField.words => texts.filterWords,
    FilterField.withTags => texts.filterWithTags,
    FilterField.withoutTags => texts.filterWithoutTags,
    FilterField.takenFrom => texts.takenFrom,
    FilterField.takenTo => texts.takenTo,
    FilterField.modifiedFrom => texts.modifiedFrom,
    FilterField.modifiedTo => texts.modifiedTo,
    FilterField.south => texts.latitudeFrom,
    FilterField.north => texts.latitudeTo,
    FilterField.west => texts.longitudeFrom,
    FilterField.east => texts.longitudeTo,
  };

  static String? _error(FilterController controller, FilterField field, AppLocalizations texts) {
    final error = controller.errors[field];
    if (error == null) return null;
    final isReversed = error == FilterError.reversed;
    return switch (field) {
      FilterField.south || FilterField.north => isReversed ? texts.latitudesReversed : texts.latitudeNotReadable,
      FilterField.west || FilterField.east => texts.longitudeNotReadable,
      FilterField.withTags || FilterField.withoutTags => texts.tagNotAllowed,
      _ => isReversed ? texts.daysReversed : texts.dayNotReadable,
    };
  }

  Widget _buildField(
    FilterController controller,
    FilterField field, {
    String? hint,
    List<Widget> actions = const [],
    bool isText = true,
  }) {
    final texts = AppLocalizations.of(context);
    return HistoryField(
      histories: widget.histories,
      name: 'filter.${field.name}',
      controller: controller.fields[field] ?? (throw StateError('every field has a text')),
      label: _label(field, texts),
      hint: hint,
      error: _error(controller, field, texts),
      actions: actions,
      autocorrect: false,
      textDirection: isText ? null : TextDirection.ltr,
    );
  }

  Widget _buildPair(Widget first, Widget second, {Widget? action}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: first),
      const SizedBox(width: 16),
      Expanded(child: second),
      ?action,
    ],
  );

  Widget _buildDays(FilterController controller, FilterField from, FilterField to) => _buildPair(
    _buildField(controller, from, hint: '2024-05-17', isText: false),
    _buildField(controller, to, hint: '2024-05-17', isText: false),
    action: Padding(
      padding: const EdgeInsets.only(top: 6),
      child: IconButton(
        icon: const Icon(Icons.calendar_month_outlined),
        tooltip: AppLocalizations.of(context).chooseDays,
        onPressed: () => unawaited(_pickDays(controller, from, to)),
      ),
    ),
  );

  /// A small box that begins where the fields begin. The whole line can be tapped.
  Widget _buildCheck(String title, {required bool value, required ValueChanged<bool> onChanged, String? hint}) {
    final ThemeData(:textTheme) = Theme.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 24,
                child: Checkbox(
                  value: value,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: (value) => onChanged(value ?? false),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.bodyLarge),
                    if (hint != null) Text(hint, style: textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKind(FilterController controller, AppLocalizations texts) {
    Widget check(PhotoKind kind, String title) => _buildCheck(
      title,
      value: controller.kind == null || controller.kind == kind,
      onChanged: (value) => controller.setShown(kind, isShown: value),
    );

    return Wrap(
      spacing: 32,
      children: [check(PhotoKind.image, texts.kindPhotos), check(PhotoKind.video, texts.kindVideos)],
    );
  }

  Widget _buildFields(FilterController controller, AppLocalizations texts) {
    const space = SizedBox(height: 8);
    Widget pickButton(IconData icon, String tooltip, VoidCallback onPressed) =>
        IconButton(icon: Icon(icon), tooltip: tooltip, onPressed: onPressed);
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        // A saved album may ask for videos while they are switched off (FIL-5).
        if (!widget.showsVideos && controller.kind != null)
          Card(
            child: ListTile(
              title: Text(controller.kind == PhotoKind.video ? texts.onlyVideos : texts.kindPhotos),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                tooltip: texts.removeCondition,
                onPressed: () => controller.kind = null,
              ),
            ),
          ),
        _buildField(
          controller,
          FilterField.place,
          hint: texts.filterPlaceHint,
          actions: [pickButton(Icons.photo_album_outlined, texts.choosePlace, () => unawaited(_pickPlace(controller)))],
        ),
        space,
        _buildField(controller, FilterField.words),
        space,
        for (final field in [FilterField.withTags, FilterField.withoutTags]) ...[
          _buildField(
            controller,
            field,
            actions: [pickButton(Icons.sell_outlined, texts.chooseTag, () => unawaited(_pickTag(controller, field)))],
          ),
          space,
        ],
        _buildCheck(
          texts.filterUntagged,
          value: controller.isUntagged,
          hint: controller.isUntagged ? texts.filterUntaggedHint : null,
          onChanged: (value) => controller.isUntagged = value,
        ),
        _buildCheck(
          texts.filterNothingDetected,
          value: controller.isWithoutLabels,
          onChanged: (value) => controller.isWithoutLabels = value,
        ),
        _buildDays(controller, FilterField.takenFrom, FilterField.takenTo),
        space,
        _buildDays(controller, FilterField.modifiedFrom, FilterField.modifiedTo),
        space,
        _buildCheck(
          texts.withoutPosition,
          value: controller.isWithoutPosition,
          onChanged: (value) => controller.isWithoutPosition = value,
        ),
        if (!controller.isWithoutPosition) ...[
          _buildPair(
            _buildField(controller, FilterField.south, hint: '41.5 N', isText: false),
            _buildField(controller, FilterField.north, hint: '43 N', isText: false),
            action: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: IconButton(
                icon: const Icon(Icons.map_outlined),
                tooltip: texts.chooseArea,
                onPressed: () => unawaited(_pickArea(controller)),
              ),
            ),
          ),
          space,
          _buildPair(
            _buildField(controller, FilterField.west, hint: '2.1 E', isText: false),
            _buildField(controller, FilterField.east, hint: '4 E', isText: false),
            // As wide as the button above.
            action: const SizedBox(width: 48),
          ),
          space,
        ],
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Text(texts.minRating, style: Theme.of(context).textTheme.bodyLarge),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    isSelected: i <= controller.minRating,
                    icon: const Icon(Icons.star_border_rounded),
                    selectedIcon: const Icon(Icons.star_rounded),
                    tooltip: texts.starsValue(i),
                    // The same star again takes them all away.
                    onPressed: () => controller.minRating = controller.minRating == i ? 0 : i,
                  ),
              ],
            ),
          ],
        ),
        if (widget.showsVideos) _buildKind(controller, texts),
      ],
    );
  }

  /// The number of photos, or what is wrong. The field itself may be out of sight, and nothing may cover OK.
  Widget _buildState(FilterController controller, AppLocalizations texts) {
    if (controller.errors.keys.firstOrNull case final field?) {
      return Text(
        '${_label(field, texts)}: ${_error(controller, field, texts)}',
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    final count = controller.count;
    return Text(count == null ? '' : texts.photoCount(count));
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return Scaffold(
      appBar: AppBar(
        title: Text(texts.filter),
        actions: [
          TextButton(onPressed: controller.clear, child: Text(texts.clear)),
          IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: texts.more,
            onPressed: () => unawaited(_openMenu(controller)),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => Column(
                children: [
                  Expanded(child: _buildFields(controller, texts)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(child: Semantics(liveRegion: true, child: _buildState(controller, texts))),
                        FilledButton(onPressed: () => _finish(controller), child: Text(texts.ok)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
