import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/editor/properties_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/history_field.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';

/// Changes title, description, date, tags, position and stars of one or several photos (15.1).
///
/// Returns the [MetadataChange], or `null` if the user gave up. Nothing is written here.
class PropertiesScreen extends StatefulWidget {
  /// Creates the editor for [count] photos.
  const PropertiesScreen({
    required this.first,
    required this.count,
    required this.histories,
    required this.pickTag,
    required this.pickTags,
    required this.pickOnMap,
    required this.pickFromPhoto,
    required this.onSettings,
    required this.onAbout,
    this.example,
    this.note,
    super.key,
  });

  /// The first photo, whose values the fields start with (EDT-1).
  final PhotoDetails first;

  /// Number of photos.
  final int count;

  /// Another one of the photos that has a date (EDT-17).
  final PhotoDetails? example;

  /// A line for the user about these photos (EDT-14).
  final String? note;

  /// Values entered before.
  final InputHistories histories;

  /// Lets the user choose one tag.
  final Future<String?> Function(BuildContext context) pickTag;

  /// Lets the user change a list of tags.
  final Future<({List<String> added, List<String> removed})?> Function(BuildContext context, List<String> tags)
  pickTags;

  /// Lets the user choose a position on a map that opens at the given one (EDT-8).
  final Future<(double, double)?> Function(BuildContext context, (double, double)? position) pickOnMap;

  /// Lets the user take the position of another photo (EDT-8).
  final Future<(double, double)?> Function(BuildContext context) pickFromPhoto;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  @override
  State<PropertiesScreen> createState() => _PropertiesScreenState();
}

class _PropertiesScreenState extends State<PropertiesScreen> {
  late final _controller = PropertiesController(first: widget.first, count: widget.count, example: widget.example);
  final _oldTexts = <TextEditingController, String>{};
  late final _fields = {
    'title': _controller.title.field,
    'description': _controller.description.field,
    'date': _controller.date,
    'tags': _controller.tags,
    'latitude': _controller.latitude,
    'longitude': _controller.longitude,
  };
  late final Map<String, String> _firstTexts;
  bool _isPicking = false;

  @override
  void initState() {
    super.initState();
    _firstTexts = {for (final MapEntry(:key, :value) in _fields.entries) key: value.text};
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _finish() {
    final change = _controller.change();
    if (change == null) return;
    // Only what the user entered, not what the photo had before.
    for (final MapEntry(key: name, value: field) in _fields.entries) {
      if (field.text != _firstTexts[name]) unawaited(widget.histories.add(_historyOf(name), field.text));
    }
    Navigator.pop(context, change.isEmpty ? null : change);
  }

  static String _historyOf(String name) => 'properties.$name';

  /// Leaves, after a question if something would be lost (EDT-5).
  Future<void> _leave() async {
    if (_controller.isChanged) {
      final texts = AppLocalizations.of(context);
      final agreed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(texts.discardChanges),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.keepEditing)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.discard)),
          ],
        ),
      );
      if (!(agreed ?? false) || !mounted) return;
    }
    Navigator.pop(context);
  }

  Future<void> _openMenu() async {
    final texts = AppLocalizations.of(context);
    Widget item(IconData icon, String title, VoidCallback action) => Builder(
      builder: (context) =>
          ListTile(leading: Icon(icon), title: Text(title), onTap: () => Navigator.pop(context, action)),
    );

    final chosen = await showMenuSheet<VoidCallback>(
      context,
      children: [
        item(Icons.backspace_outlined, texts.clearFields, _controller.clear),
        item(Icons.settings_outlined, texts.settings, widget.onSettings),
        item(Icons.help_outline, texts.about, widget.onAbout),
      ],
    );
    if (mounted) chosen?.call();
  }

  /// A typed `#` opens the tag picker. The chosen tag becomes a hashtag in the text and one of the tags.
  Future<void> _onTextTyped(TextEditingController field) async {
    final (old, now) = (_oldTexts[field] ?? '', field.value);
    _oldTexts[field] = now.text;
    final at = now.selection.baseOffset;
    final isHash = now.text.length == old.length + 1 && at > 0 && now.text[at - 1] == '#';
    if (!isHash || _isPicking) return;
    // Inside a word it is only a character.
    if (at > 1 && now.text[at - 2].trim().isNotEmpty) return;
    _isPicking = true;
    final tag = await widget.pickTag(context);
    _isPicking = false;
    if (tag == null || !mounted || field.text != now.text) return;
    final word = '${tag.replaceAll(RegExp(r'\s+'), '_')} ';
    field.value = TextEditingValue(
      text: now.text.replaceRange(at, at, word),
      selection: TextSelection.collapsed(offset: at + word.length),
    );
    _oldTexts[field] = field.text;
    _controller.addTag(tag);
  }

  Future<void> _pickTags() async {
    final chosen = await widget.pickTags(context, _controller.typedTags);
    if (chosen != null && mounted) _controller.changeTags(added: chosen.added, removed: chosen.removed);
  }

  Future<void> _pickPosition(Future<(double, double)?> Function(BuildContext context) pick) async {
    final position = await pick(context);
    if (position != null && mounted) _controller.setPosition(position);
  }

  Future<void> _pickDate() async {
    final start = _controller.typedDate ?? widget.first.taken ?? DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: DateTime(start.year, start.month, start.day),
      firstDate: DateTime(1800),
      lastDate: DateTime(2100),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: start.hour, minute: start.minute),
    );
    if (time == null || !mounted) return;
    final isSameMinute = time.hour == start.hour && time.minute == start.minute;
    _controller.date.text = formatDayAndTime(
      DateTime.utc(day.year, day.month, day.day, time.hour, time.minute, isSameMinute ? start.second : 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(texts.editProperties),
          actions: [
            IconButton(icon: const Icon(Icons.more_vert), tooltip: texts.more, onPressed: () => unawaited(_openMenu())),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                children: [
                  Expanded(
                    child: ListenableBuilder(
                      listenable: _controller,
                      builder: (context, _) => _buildFields(context, texts),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: OverflowBar(
                      alignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        TextButton(onPressed: () => unawaited(_leave()), child: Text(texts.cancel)),
                        FilledButton(onPressed: _finish, child: Text(texts.ok)),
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

  Widget _buildFields(BuildContext context, AppLocalizations texts) {
    final PropertiesController(:errors, :count) = _controller;
    final small = Theme.of(context).textTheme.bodySmall;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        if (count > 1) Text(texts.editsPhotos(count), style: Theme.of(context).textTheme.titleSmall),
        if (widget.note case final note?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(note, style: small),
          ),
        ..._buildText('title', texts.fieldTitle, _controller.title, texts),
        ..._buildText('description', texts.fieldDescription, _controller.description, texts, maxLines: 5),
        const SizedBox(height: 8),
        HistoryField(
          histories: widget.histories,
          name: _historyOf('date'),
          controller: _controller.date,
          keyboardType: TextInputType.datetime,
          textDirection: TextDirection.ltr,
          label: texts.fieldDate,
          hint: texts.fieldDateHint,
          error: errors.contains(PropertyError.date) ? texts.dateNotReadable : null,
          actions: [
            IconButton(
              icon: const Icon(Icons.calendar_month_outlined),
              tooltip: texts.pickDate,
              onPressed: () => unawaited(_pickDate()),
            ),
          ],
        ),
        if (_controller.asksDateMeaning) _buildDateMeaning(context, texts),
        const SizedBox(height: 8),
        HistoryField(
          histories: widget.histories,
          name: _historyOf('tags'),
          controller: _controller.tags,
          maxLines: null,
          label: texts.fieldTags,
          hint: texts.fieldTagsHint,
          error: errors.contains(PropertyError.tags) ? texts.tagNotAllowed : null,
          actions: [
            IconButton(
              icon: const Icon(Icons.sell_outlined),
              tooltip: texts.setTags,
              onPressed: () => unawaited(_pickTags()),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _buildDegrees(
                'latitude',
                _controller.latitude,
                texts.fieldLatitude,
                errors.contains(PropertyError.latitude) ? texts.latitudeNotReadable : null,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _buildDegrees(
                'longitude',
                _controller.longitude,
                texts.fieldLongitude,
                errors.contains(PropertyError.longitude) ? texts.longitudeNotReadable : null,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.map_outlined),
              label: Text(texts.fromMap),
              onPressed: () =>
                  unawaited(_pickPosition((context) => widget.pickOnMap(context, _controller.typedPosition))),
            ),
            TextButton.icon(
              icon: const Icon(Icons.photo_outlined),
              label: Text(texts.fromPhoto),
              onPressed: () => unawaited(_pickPosition(widget.pickFromPhoto)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(texts.fieldRating, style: small),
        Row(
          children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                isSelected: i <= _controller.stars,
                icon: const Icon(Icons.star_border_rounded),
                selectedIcon: const Icon(Icons.star_rounded),
                tooltip: texts.starsValue(i),
                // The same star again takes them all away.
                onPressed: () => _controller.stars = _controller.stars == i ? 0 : i,
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildDegrees(String name, TextEditingController field, String label, String? error) => HistoryField(
    histories: widget.histories,
    name: _historyOf(name),
    controller: field,
    // Digits, a point, a sign and the letters of the directions.
    keyboardType: TextInputType.text,
    textDirection: TextDirection.ltr,
    autocorrect: false,
    label: label,
    error: error,
    onChanged: _controller.splitPastedPosition,
  );

  List<Widget> _buildText(String name, String label, AppendableText text, AppLocalizations texts, {int maxLines = 1}) {
    _oldTexts.putIfAbsent(text.field, () => text.field.text);
    final hasOld = widget.count > 1 || text.initial.isNotEmpty;
    return [
      const SizedBox(height: 8),
      HistoryField(
        histories: widget.histories,
        name: _historyOf(name),
        controller: text.field,
        maxLines: maxLines,
        textCapitalization: TextCapitalization.sentences,
        label: label,
        onChanged: (_) => unawaited(_onTextTyped(text.field)),
      ),
      if (hasOld && text.isChanged && text.field.text.trim().isNotEmpty)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(texts.appendText),
          subtitle: Text(texts.appendTextHint),
          value: text.isAppended,
          onChanged: (value) => setState(() => text.isAppended = value ?? false),
        ),
    ];
  }

  Widget _buildDateMeaning(BuildContext context, AppLocalizations texts) {
    final PropertiesController(:shift, :typedDate, :example, :dateMeaning) = _controller;
    final theme = Theme.of(context);
    final taken = example?.taken;
    final changed = switch (dateMeaning) {
      DateMeaning.same => typedDate,
      DateMeaning.shift when shift != null => taken?.add(shift),
      _ => null,
    };
    return RadioGroup<DateMeaning>(
      groupValue: dateMeaning,
      onChanged: (value) => _controller.dateMeaning = value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          Text(texts.dateMeaning(widget.count), style: theme.textTheme.bodyMedium),
          RadioListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: DateMeaning.same,
            title: Text(texts.sameDate),
          ),
          if (shift != null)
            RadioListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: DateMeaning.shift,
              title: Text(texts.shiftDates('${shift.isNegative ? '−' : '+'}${_shiftText(shift.abs(), texts)}')),
              subtitle: Text(texts.shiftDatesHint),
            ),
          if (example != null && taken != null && changed != null)
            Text(
              texts.dateExample(example.name, formatDayAndTime(taken), formatDayAndTime(changed)),
              style: theme.textTheme.bodySmall,
            ),
          if (_controller.errors.contains(PropertyError.dateMeaning))
            Text(texts.dateMeaningMissing, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
        ],
      ),
    );
  }

  static String _shiftText(Duration shift, AppLocalizations texts) {
    final rest = shift - Duration(days: shift.inDays);
    final time = [
      rest.inHours,
      rest.inMinutes % 60,
      rest.inSeconds % 60,
    ].map((value) => '$value'.padLeft(2, '0')).join(':');
    return shift.inDays == 0 ? time : '${texts.days(shift.inDays)} $time';
  }
}
