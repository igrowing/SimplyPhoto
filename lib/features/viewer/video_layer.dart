import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/video_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/video_playback.dart';

/// The moving picture over the still one. Lies inside the page, so it is zoomed with it.
class VideoPicture extends StatelessWidget {
  /// Creates the picture of [id].
  const VideoPicture({required this.controller, required this.id, super.key});

  /// Plays the video.
  final VideoController controller;

  /// The video of this page.
  final PhotoId id;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final playback = controller.video == id ? controller.playback : null;
      return playback == null ? const SizedBox.shrink() : playback.buildPicture();
    },
  );
}

/// Play button and controls of a video (VID-1, VID-2).
class VideoControls extends StatelessWidget {
  /// Creates the controls of [id]. [bottom] is the room for the toolbar.
  const VideoControls({
    required this.controller,
    required this.id,
    required this.bottom,
    required this.onPlay,
    required this.onClose,
    super.key,
  });

  /// Plays the video.
  final VideoController controller;

  /// The video of this page.
  final PhotoId id;

  /// Room below the controls.
  final double bottom;

  /// Called when the play button is tapped.
  final VoidCallback onPlay;

  /// Called when the user wants to go back to the photos.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => switch (controller.stateOf(id)) {
        VideoState.still => Center(
          child: IconButton.filled(
            tooltip: texts.play,
            iconSize: 48,
            style: IconButton.styleFrom(
              backgroundColor: colors.surface.withValues(alpha: 0.8),
              foregroundColor: colors.onSurface,
            ),
            onPressed: onPlay,
            icon: const Icon(Icons.play_arrow),
          ),
        ),
        VideoState.opening => const Center(child: CircularProgressIndicator()),
        VideoState.playing => const SizedBox.shrink(),
        VideoState.paused => switch (controller.playback) {
          final playback? => Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottom),
              child: _Controls(controller: controller, playback: playback, onClose: onClose),
            ),
          ),
          null => const SizedBox.shrink(),
        },
      },
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.controller, required this.playback, required this.onClose});

  final VideoController controller;
  final VideoPlayback playback;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    const style = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    // Video controls are the same in every language (NFR-16).
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        color: colors.surface.withValues(alpha: 0.8),
        child: SafeArea(
          top: false,
          bottom: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListenableBuilder(
                  listenable: playback,
                  builder: (context, _) {
                    final end = playback.length.inMilliseconds.toDouble();
                    final now = playback.position.inMilliseconds.toDouble().clamp(0.0, end);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(
                        children: [
                          Text(formatDuration(playback.position), style: style),
                          Expanded(
                            child: Semantics(
                              label: texts.position,
                              child: Slider(
                                value: now,
                                max: end,
                                semanticFormatterCallback: (value) =>
                                    formatDuration(Duration(milliseconds: value.round())),
                                onChanged: (value) => unawaited(controller.seek(Duration(milliseconds: value.round()))),
                              ),
                            ),
                          ),
                          Text(formatDuration(playback.length), style: style),
                        ],
                      ),
                    );
                  },
                ),
                IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(foregroundColor: colors.onSurface, iconSize: 32),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        tooltip: texts.back10,
                        onPressed: () => unawaited(controller.jump(-videoJump)),
                        icon: const Icon(Icons.replay_10),
                      ),
                      IconButton(
                        tooltip: texts.resume,
                        onPressed: controller.toggle,
                        icon: const Icon(Icons.play_arrow),
                      ),
                      IconButton(tooltip: texts.closeVideo, onPressed: onClose, icon: const Icon(Icons.close)),
                      IconButton(
                        tooltip: texts.forward10,
                        onPressed: () => unawaited(controller.jump(videoJump)),
                        icon: const Icon(Icons.forward_10),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
