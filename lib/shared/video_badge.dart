import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';

/// Tells a video from a photo (GAL-7).
class VideoBadge extends StatelessWidget {
  /// Creates the badge.
  const VideoBadge({required this.duration, super.key});

  /// Length of the video, `null` if there is no room for it.
  final Duration? duration;

  @override
  Widget build(BuildContext context) {
    final duration = this.duration;
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.play_arrow, size: 14, color: colors.onSurface),
              if (duration != null)
                Text(
                  formatDuration(duration),
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(color: colors.onSurface, fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
