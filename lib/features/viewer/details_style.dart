import 'package:flutter/material.dart';

/// How much of the photo the ground of the details covers. More than that of the curves, as text has to be read on it.
const double detailsOpacity = 0.6;

/// Size of the text in the table of the details. Small, so that much of the photo and its histogram stays visible.
const double _tableTextSize = 10;

/// Style of the text in the table of the details (DET-11).
TextStyle detailsTableStyle(BuildContext context) =>
    detailsTextStyle(context, Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: _tableTextSize));

/// [style] in the colour that contrasts with the theme, with a thin outline in the colour of the ground (DET-12).
TextStyle detailsTextStyle(BuildContext context, TextStyle? style) {
  final colors = Theme.of(context).colorScheme;
  return (style ?? const TextStyle()).copyWith(
    color: colors.onSurface,
    shadows: [
      for (final offset in const [Offset(0.7, 0), Offset(-0.7, 0), Offset(0, 0.7), Offset(0, -0.7)])
        Shadow(color: colors.surface, offset: offset, blurRadius: 1),
    ],
  );
}
