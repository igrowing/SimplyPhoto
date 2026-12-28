import 'package:flutter/material.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

/// Blue of the app icon. The colours derive from it where the system offers none of its own (LOK-1).
const Color iconBlue = Color(0xFF1A80D2);

/// Keeps messages off the toolbar of the viewer, which is at the right edge of a wide screen. A tap meant for a button
/// must not reach a message, such as its "Undo".
class MessagePlace extends StatelessWidget {
  /// Applies to the messages of [child].
  const MessagePlace({required this.child, super.key});

  /// The app below its theme.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final messages = theme.snackBarTheme;
    final inset = messages.insetPadding ?? EdgeInsets.zero;
    final right = size.width <= size.height
        ? inset.right
        : inset.right + verticalPhotoToolbarWidth + MediaQuery.paddingOf(context).right;
    // Always a theme, so that the screens below keep their state when the phone is turned.
    return Theme(
      data: theme.copyWith(
        snackBarTheme: messages.copyWith(insetPadding: inset.copyWith(right: right)),
      ),
      child: child,
    );
  }
}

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
