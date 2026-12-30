import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/motion_controller.dart';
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

/// The clip over the photo it belongs to. It fills the place of the photo, also if its shape is a little different.
class MotionPicture extends StatelessWidget {
  /// Creates the picture of [id].
  const MotionPicture({required this.controller, required this.id, super.key});

  /// Plays the clip.
  final MotionController controller;

  /// The photo of this page.
  final PhotoId id;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final playback = controller.photo == id ? controller.playback : null;
      if (playback == null) return const SizedBox.shrink();
      return FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: 1000 * playback.aspect, height: 1000, child: playback.buildPicture()),
      );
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
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              IconButton.filled(
                tooltip: controller.placeOf(id) == null ? texts.play : texts.resume,
                iconSize: 48,
                style: IconButton.styleFrom(
                  backgroundColor: colors.surface.withValues(alpha: 0.8),
                  foregroundColor: colors.onSurface,
                ),
                onPressed: onPlay,
                icon: const Icon(Icons.play_arrow),
              ),
              // Below the button, which stays in the middle (VID-13).
              if (controller.placeOf(id) case final place?)
                Positioned(top: 72, child: _Pill(child: Text(formatDuration(place)))),
            ],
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

/// A small sign over the picture.
class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(color: colors.surface.withValues(alpha: 0.8), shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: DefaultTextStyle(
          style: TextStyle(color: colors.onSurface, fontFeatures: const [FontFeature.tabularFigures()]),
          child: child,
        ),
      ),
    );
  }
}

/// Shows at the top what a finger does to the playing video: the speed (VID-10) or the volume (VID-11).
class VideoSigns extends StatelessWidget {
  /// Creates the signs.
  const VideoSigns({required this.controller, required this.volume, super.key});

  /// Plays the video.
  final VideoController controller;

  /// The volume to show, `null` for none.
  final ValueListenable<double?> volume;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: SafeArea(
        // As the controls, the same in every language (NFR-16).
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ListenableBuilder(
                listenable: Listenable.merge([controller, volume]),
                builder: (context, _) {
                  final colors = Theme.of(context).colorScheme;
                  if (volume.value case final volume?) {
                    return _Pill(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Icon(volume == 0 ? Icons.volume_off : Icons.volume_up, size: 20, color: colors.onSurface),
                          SizedBox(width: 120, child: LinearProgressIndicator(value: volume)),
                        ],
                      ),
                    );
                  }
                  if (!controller.isHeld) return const SizedBox.shrink();
                  return _Pill(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Text(formatSpeed(heldVideoSpeed(controller.speed))),
                        Icon(Icons.fast_forward, size: 20, color: colors.onSurface),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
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
                      Tooltip(
                        message: texts.videoSpeed,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: colors.onSurface,
                            minimumSize: const Size(56, 48),
                          ),
                          onPressed: () => unawaited(controller.changeSpeed()),
                          child: Text(formatSpeed(controller.speed), style: style.copyWith(fontSize: 18)),
                        ),
                      ),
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
