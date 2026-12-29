import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/face_image.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/selected_mark.dart';

/// The answer of [FacePickerScreen]: the photo with the face, or `null` if the app chooses.
typedef PickedFace = ({PhotoId? photo});

/// Lets the user choose the face for the tile of a person (PEO-24). A tap answers with a [PickedFace].
class FacePickerScreen extends StatefulWidget {
  /// Creates the screen for [person].
  const FacePickerScreen({required this.photos, required this.person, super.key});

  /// The library.
  final PhotoRepository photos;

  /// Whose faces are shown.
  final int person;

  @override
  State<FacePickerScreen> createState() => _FacePickerScreenState();
}

class _FacePickerScreenState extends State<FacePickerScreen> {
  static final _log = Logger('FacePickerScreen');
  static const double _gap = 8;
  static const double _cellWidth = 120;

  late final Future<FaceChoice> _choice = _read();

  Future<FaceChoice> _read() async {
    try {
      return await widget.photos.people.facesOf(widget.person);
    } on Exception catch (e, s) {
      _log.severe('The faces of a person could not be read', e, s);
      rethrow;
    }
  }

  Widget _buildFaces(FaceChoice choice, AppLocalizations texts) {
    final FaceChoice(:faces, :chosen) = choice;
    // The one chosen is next to "Automatic", so that it is always in view.
    final others = [
      ?chosen,
      for (final face in faces)
        if (face != chosen) face,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final padding = MediaQuery.paddingOf(context);
        final width = box.maxWidth - padding.horizontal - 2 * _gap;
        final columns = columnsFor(width: width, cellWidth: _cellWidth);
        final side = (width - (columns - 1) * _gap) / columns;
        return GridView.builder(
          padding: padding.copyWith(top: 0) + const EdgeInsets.all(_gap),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: _gap,
            crossAxisSpacing: _gap,
          ),
          itemCount: others.length + 1,
          itemBuilder: (context, index) {
            final isAutomatic = index == 0;
            final face = isAutomatic ? faces.first : others[index - 1];
            return _FaceCell(
              photos: widget.photos,
              face: face,
              side: side,
              label: isAutomatic ? texts.faceAutomatic : null,
              description: isAutomatic ? texts.faceAutomatic : texts.photoNumber(index, others.length),
              isSelected: isAutomatic ? chosen == null : face == chosen,
              onTap: () => Navigator.pop<PickedFace>(context, (photo: isAutomatic ? null : face.photo.id)),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(texts.chooseFace)),
      body: FutureBuilder(
        future: _choice,
        builder: (context, snapshot) {
          if (snapshot.hasError) return MessageView(icon: Icons.error_outline, text: texts.photosFailed);
          final choice = snapshot.data;
          if (choice == null) return const SizedBox.shrink();
          if (choice.faces.isEmpty) return MessageView(icon: Icons.person_outline, text: texts.nothingToShow);
          return _buildFaces(choice, texts);
        },
      ),
    );
  }
}

class _FaceCell extends StatelessWidget {
  const _FaceCell({
    required this.photos,
    required this.face,
    required this.side,
    required this.label,
    required this.description,
    required this.isSelected,
    required this.onTap,
  });

  final PhotoRepository photos;
  final FacePicture face;
  final double side;

  /// Written on the picture.
  final String? label;

  /// For the screen reader.
  final String description;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isSelected,
    label: description,
    excludeSemantics: true,
    onTap: onTap,
    child: Stack(
      fit: StackFit.expand,
      children: [
        FaceView(photos: photos, face: face, side: side),
        if (label case final label?)
          Align(
            alignment: Alignment.bottomCenter,
            child: ColoredBox(
              color: const Color(0xA6000000),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: SizedBox(
                  width: double.infinity,
                  // A long word gets smaller letters instead of being cut.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Colors.white)),
                  ),
                ),
              ),
            ),
          ),
        if (isSelected) const SelectedMark(isSmall: true),
        Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap),
        ),
      ],
    ),
  );
}
