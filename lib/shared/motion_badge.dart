import 'package:flutter/material.dart';

/// Tells that a clip is inside a photo (VIE-31).
class MotionBadge extends StatelessWidget {
  /// Creates the badge with a sign of [size].
  const MotionBadge({this.size = 16, super.key});

  /// Width and height of the sign.
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.surface.withValues(alpha: 0.8), shape: BoxShape.circle),
      child: Padding(
        padding: EdgeInsets.all(size / 8),
        child: Icon(Icons.motion_photos_on_outlined, size: size, color: colors.onSurface),
      ),
    );
  }
}
