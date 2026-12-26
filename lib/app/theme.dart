import 'package:flutter/material.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

/// Blue of the app icon. The colours derive from it where the system offers none of its own (LOK-1).
const Color iconBlue = Color(0xFF1A80D2);

/// Builds the Material theme for [brightness] from the colour [accent] of the system, if it has one.
ThemeData buildTheme(Brightness brightness, {int? accent}) {
  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: accent == null ? iconBlue : Color(accent), brightness: brightness),
  );
  final colors = theme.colorScheme;
  return theme.copyWith(
    // Messages would be dark in the light theme. They lie above the toolbar, as a long task can take a while (OPS-11).
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      insetPadding: const EdgeInsets.fromLTRB(12, 8, 12, photoToolbarHeight + 8),
      backgroundColor: colors.surfaceContainerHigh,
      contentTextStyle: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurface),
      actionTextColor: colors.primary,
    ),
  );
}
