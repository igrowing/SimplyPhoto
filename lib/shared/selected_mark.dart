import 'package:flutter/material.dart';

/// Frame and mark of what is selected. The same in both themes, as it lies on photos (SEL-1).
const selectionColor = Color(0xFF00C853);

/// Marks a selected photo or album clearly, on light and on dark photos (SEL-1, COL-24).
class SelectedMark extends StatelessWidget {
  /// Creates the mark. A photo of few pixels gets a smaller one.
  const SelectedMark({this.isSmall = false, super.key});

  /// Whether it is smaller.
  final bool isSmall;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: selectionColor.withValues(alpha: 0.2),
      border: Border.all(color: selectionColor, width: isSmall ? 3 : 5),
    ),
    child: Align(
      alignment: AlignmentDirectional.topStart,
      child: Padding(
        padding: EdgeInsets.all(isSmall ? 3 : 8),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: selectionColor,
            shape: BoxShape.circle,
            // Keeps the mark apart from a photo of the same colour.
            boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 3)],
          ),
          child: Icon(Icons.check, size: isSmall ? 21 : 33, color: Colors.black),
        ),
      ),
    ),
  );
}
