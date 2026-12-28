import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_questions.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';

/// Lets the user choose one of the values typed before in the field [name], or delete them (14.4). Returns the chosen
/// one.
Future<String?> showHistory(BuildContext context, InputHistories histories, String name) async {
  final texts = AppLocalizations.of(context);
  var history = await histories.of(name);
  if (!context.mounted) return null;
  return showMenuSheet<String>(
    context,
    title: texts.earlierEntries,
    children: [
      StatefulBuilder(
        builder: (context, setState) {
          Future<void> delete(Future<void> Function() work, {required String title, String? text}) async {
            if (!await askWhether(context, title: title, action: texts.delete, text: text)) return;
            await work();
            history = await histories.of(name);
            if (!context.mounted) return;
            if (history.values.isEmpty) return Navigator.pop(context);
            setState(() {});
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final value in history.values)
                ListTile(
                  // Only shortened here (HIS-1).
                  title: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: texts.deleteEntry,
                    onPressed: () => unawaited(
                      delete(() => histories.remove(name, value), title: texts.deleteEntryQuestion, text: value),
                    ),
                  ),
                  onTap: () => Navigator.pop(context, value),
                ),
              ListTile(
                leading: const Icon(Icons.delete_sweep_outlined),
                title: Text(texts.deleteAllEntries),
                onTap: () => unawaited(delete(() => histories.clear(name), title: texts.deleteAllEntriesQuestion)),
              ),
            ],
          );
        },
      ),
    ],
  );
}

/// Puts [text] into [field] with the cursor behind it.
void setFieldText(TextEditingController field, String text) => field.value = TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: text.length),
);

/// A text field that offers the last values entered in it (14.4). The button for them is there while the user is in
/// the field.
class HistoryField extends StatefulWidget {
  /// Creates the field. Its values are remembered under [name].
  const HistoryField({
    required this.histories,
    required this.name,
    required this.controller,
    required this.label,
    this.hint,
    this.error,
    this.actions = const [],
    this.onChanged,
    this.keyboardType,
    this.textDirection,
    this.textCapitalization = TextCapitalization.none,
    this.autocorrect = true,
    this.maxLines = 1,
    super.key,
  });

  /// What was typed before.
  final InputHistories histories;

  /// Name of the field in [histories].
  final String name;

  /// The text.
  final TextEditingController controller;

  /// Name of the field on the screen.
  final String label;

  /// Example of a value.
  final String? hint;

  /// What is wrong with the value.
  final String? error;

  /// Other buttons at the end of the field.
  final List<Widget> actions;

  /// Called after the user changed the text, also by choosing an earlier one.
  final ValueChanged<String>? onChanged;

  /// Kind of the keyboard.
  final TextInputType? keyboardType;

  /// Direction, if it does not follow the language.
  final TextDirection? textDirection;

  /// Which letters begin large.
  final TextCapitalization textCapitalization;

  /// Whether the keyboard may correct words.
  final bool autocorrect;

  /// Largest number of lines, `null` for any.
  final int? maxLines;

  @override
  State<HistoryField> createState() => _HistoryFieldState();
}

class _HistoryFieldState extends State<HistoryField> {
  final _focus = FocusNode();
  InputHistory _history = const InputHistory();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() {
    setState(() {});
    if (_focus.hasFocus) unawaited(_load());
  }

  Future<void> _load() async {
    final history = await widget.histories.of(widget.name);
    if (mounted) setState(() => _history = history);
  }

  Future<void> _choose() async {
    final chosen = await showHistory(context, widget.histories, widget.name);
    if (!mounted) return;
    if (chosen != null) {
      setFieldText(widget.controller, chosen);
      widget.onChanged?.call(chosen);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final buttons = [
      if (_focus.hasFocus && _history.values.isNotEmpty)
        IconButton(
          icon: const Icon(Icons.history),
          tooltip: AppLocalizations.of(context).earlierEntries,
          onPressed: () => unawaited(_choose()),
        ),
      ...widget.actions,
    ];
    return TextField(
      controller: widget.controller,
      focusNode: _focus,
      minLines: widget.maxLines == 1 ? null : 1,
      maxLines: widget.maxLines,
      keyboardType: widget.keyboardType,
      textDirection: widget.textDirection,
      textCapitalization: widget.textCapitalization,
      autocorrect: widget.autocorrect,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        errorText: widget.error,
        errorMaxLines: 4,
        suffixIcon: buttons.isEmpty ? null : Row(mainAxisSize: MainAxisSize.min, children: buttons),
      ),
    );
  }
}
