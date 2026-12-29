import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// Asks for the name of an album, a folder, a photo or a person until [submit] accepts it or the user gives up.
///
/// The [hint] stands below the field. [submit] throws a [FolderException] if the name cannot be used. The reason then appears below the field.
Future<void> showNameDialog(
  BuildContext context, {
  required String title,
  required String action,
  required Future<void> Function(String name) submit,
  String initial = '',
  String? suffix,
  String? hint,
}) => showDialog<void>(
  context: context,
  builder: (context) =>
      _NameDialog(title: title, action: action, submit: submit, initial: initial, suffix: suffix, hint: hint),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.action,
    required this.submit,
    required this.initial,
    required this.suffix,
    required this.hint,
  });

  final String title;
  final String action;
  final Future<void> Function(String name) submit;
  final String initial;

  /// Part of the name that stays, such as an extension.
  final String? suffix;
  final String? hint;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initial,
      selection: TextSelection(baseOffset: 0, extentOffset: widget.initial.length),
    ),
  );
  FolderProblem? _problem;
  bool _isBusy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    FolderProblem? problem;
    try {
      await widget.submit(_name.text);
    } on FolderException catch (e) {
      problem = e.problem;
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: texts.albumName,
          suffixText: widget.suffix,
          helperText: widget.hint,
          helperMaxLines: 4,
          errorMaxLines: 4,
          errorText: switch (_problem) {
            FolderProblem.name => texts.nameNotAllowed,
            FolderProblem.exists => texts.nameExists,
            FolderProblem.failed => texts.folderFailed,
            null => null,
          },
        ),
        onChanged: (_) {
          if (_problem != null) setState(() => _problem = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        FilledButton(onPressed: _isBusy ? null : _submit, child: Text(widget.action)),
      ],
    );
  }
}
