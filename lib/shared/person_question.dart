import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/face_image.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

class _Faces extends StatelessWidget {
  const _Faces({required this.photos, required this.faces, required this.side});

  final PhotoRepository photos;
  final List<FacePicture> faces;
  final double side;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      for (final face in faces)
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: FaceView(photos: photos, face: face, side: side),
        ),
    ],
  );
}

/// The faces of both persons side by side.
class _BothFaces extends StatelessWidget {
  const _BothFaces({required this.photos, required this.question, required this.side});

  final PhotoRepository photos;
  final PersonQuestion question;
  final double side;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 24,
    runSpacing: 8,
    children: [
      for (final faces in [question.faces, question.otherFaces]) _Faces(photos: photos, faces: faces, side: side),
    ],
  );
}

/// Asks whether the person who gets the name [name] is the one who has it already (PEO-10). `null` if the user gave up.
Future<bool?> askSamePerson(
  BuildContext context, {
  required PhotoRepository photos,
  required PersonQuestion question,
  required String name,
}) => showDialog<bool>(
  context: context,
  builder: (context) {
    final texts = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(texts.samePerson),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Text(texts.samePersonText(name)),
            _BothFaces(photos: photos, question: question, side: 72),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.answerNo)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.answerYes)),
      ],
    );
  },
);

/// Asks whether [albums] show the same person, and for the name (PEO-20). The answer is the name, empty for none, or
/// `null` if the user gave up.
Future<String?> askToMerge(BuildContext context, {required PhotoRepository photos, required List<Album> albums}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _MergeDialog(photos: photos, albums: albums),
    );

class _MergeDialog extends StatefulWidget {
  const _MergeDialog({required this.photos, required this.albums});

  final PhotoRepository photos;
  final List<Album> albums;

  @override
  State<_MergeDialog> createState() => _MergeDialogState();
}

class _MergeDialogState extends State<_MergeDialog> {
  late final _names = {
    for (final album in widget.albums)
      if (album.name.isNotEmpty) album.name,
  };
  late final _name = TextEditingController(text: _names.firstOrNull);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(texts.samePerson),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            _Faces(photos: widget.photos, faces: [for (final album in widget.albums) ?album.face], side: 72),
            Text(texts.mergeText),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: texts.mergeName),
            ),
            if (_names.length > 1)
              Wrap(
                spacing: 8,
                children: [
                  for (final name in _names) ActionChip(label: Text(name), onPressed: () => _name.text = name),
                ],
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        FilledButton(onPressed: () => Navigator.pop(context, _name.text.trim()), child: Text(texts.merge)),
      ],
    );
  }
}

/// The album of the person with the number [person], with a question above it if somebody resembles them (PEO-19).
class PersonAlbum extends StatefulWidget {
  /// Puts the question above [child].
  const PersonAlbum({required this.photos, required this.person, required this.child, super.key});

  /// The library.
  final PhotoRepository photos;

  /// Whose album it is.
  final int person;

  /// The photos.
  final Widget child;

  @override
  State<PersonAlbum> createState() => _PersonAlbumState();
}

class _PersonAlbumState extends State<PersonAlbum> {
  static final _log = Logger('PersonAlbum');

  late final StreamSubscription<void> _changes;
  PersonQuestion? _question;
  bool _isLooking = false;
  bool _isAnswering = false;

  @override
  void initState() {
    super.initState();
    _changes = widget.photos.changes.listen((_) {
      // The question the user is reading stays.
      if (_question == null) unawaited(_look());
    });
    unawaited(_look());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _look() async {
    if (_isLooking) return;
    _isLooking = true;
    try {
      final question = await widget.photos.people.resembling(widget.person);
      if (mounted) setState(() => _question = question);
    } on Exception catch (e, s) {
      _log.severe('Similar persons could not be looked for', e, s);
    } finally {
      _isLooking = false;
    }
  }

  Future<void> _answer(PersonQuestion question, {required bool isSame}) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    final people = widget.photos.people;
    setState(() => _isAnswering = true);
    try {
      await (isSame ? people.merge([question.person, question.other]) : people.keepApart(question));
      if (mounted) setState(() => _question = null);
      await _look();
    } on Exception catch (e, s) {
      _log.severe('The answer could not be saved', e, s);
      messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
    } finally {
      if (mounted) setState(() => _isAnswering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final question = _question;
    return Column(
      children: [
        // Whoever the phone was lent to changes nothing (PIN-3).
        if (question != null && !PinnedScope.of(context)) _buildQuestion(question),
        Expanded(child: widget.child),
      ],
    );
  }

  Widget _buildQuestion(PersonQuestion question) {
    final texts = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ConstrainedBox(
      // Large letters on a small screen leave room for the photos.
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 2),
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(texts.samePerson, style: theme.textTheme.titleMedium),
              if (question.otherName case final name?) Text(texts.samePersonText(name)),
              _BothFaces(photos: widget.photos, question: question, side: 48),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _isAnswering ? null : () => unawaited(_answer(question, isSame: false)),
                    child: Text(texts.answerNo),
                  ),
                  FilledButton.tonal(
                    onPressed: _isAnswering ? null : () => unawaited(_answer(question, isSame: true)),
                    child: Text(texts.answerYes),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
