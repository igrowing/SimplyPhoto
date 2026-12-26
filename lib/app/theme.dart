import 'package:flutter/material.dart';

/// Blue of the app icon. The colours derive from it where the system offers none of its own (LOK-1).
const Color iconBlue = Color(0xFF1A80D2);

/// Builds the Material theme for [brightness] from the colour [accent] of the system, if it has one.
ThemeData buildTheme(Brightness brightness, {int? accent}) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: accent == null ? iconBlue : Color(accent), brightness: brightness),
);
