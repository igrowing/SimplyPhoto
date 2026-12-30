import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/app_playback.dart';
import 'package:video_player/video_player.dart';

/// Whether AVI videos can be played on [platform]. The iPhone has no reader for them (LIB-24).
bool playsAviOn(TargetPlatform platform) => platform != TargetPlatform.iOS;

/// Whether this phone plays AVI videos.
bool get playsAvi => playsAviOn(defaultTargetPlatform);

/// Opens a video, or the [MotionClip] inside a photo. Throws an [Exception] if it cannot be played (VID-6, VIE-35).
typedef VideoOpener = Future<VideoPlayback> Function(PhotoAddress file, {MotionClip? clip});

/// One opened video. Tells its listeners when something changes.
abstract interface class VideoPlayback implements Listenable {
  /// Length.
  Duration get length;

  /// Where it is now.
  Duration get position;

  /// Whether it is running.
  bool get isPlaying;

  /// Whether it has reached its end.
  bool get isEnded;

  /// Whether it broke off with an error.
  bool get hasFailed;

  /// Width divided by height of the upright picture.
  double get aspect;

  /// The moving picture.
  Widget buildPicture();

  /// Starts or resumes.
  Future<void> play();

  /// Pauses.
  Future<void> pause();

  /// Plays at [speed] times the usual speed, now or once it plays. Voices keep their pitch (VID-9).
  Future<void> setSpeed(double speed);

  /// Moves to [position].
  Future<void> seek(Duration position);

  /// Ends playing and frees the player.
  Future<void> close();
}

/// Opens [file] with a player of the app if it is an MPEG-1 or AVI video or if a [clip] in it is wanted, otherwise with
/// the player of the system.
Future<VideoPlayback> openAnyVideo(PhotoAddress file, {MotionClip? clip}) async =>
    await openAppVideo(file, clip: clip) ?? await openSystemVideo(file);

/// Opens [video] with the player of the system.
Future<VideoPlayback> openSystemVideo(PhotoAddress video) async {
  final player = VideoPlayerController.contentUri(Uri.parse(video.uri));
  try {
    await player.initialize();
  } on Object {
    await player.dispose();
    rethrow;
  }
  return _PlayerPlayback(player);
}

class _PlayerPlayback implements VideoPlayback {
  _PlayerPlayback(this._player);

  final VideoPlayerController _player;

  @override
  Duration get length => _player.value.duration;

  @override
  Duration get position => _player.value.position;

  @override
  bool get isPlaying => _player.value.isPlaying;

  @override
  bool get isEnded => _player.value.isCompleted;

  @override
  bool get hasFailed => _player.value.hasError;

  @override
  double get aspect => _player.value.aspectRatio;

  @override
  Widget buildPicture() => VideoPlayer(_player);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> setSpeed(double speed) => _player.setPlaybackSpeed(speed);

  @override
  Future<void> seek(Duration position) => _player.seekTo(position);

  @override
  Future<void> close() => _player.dispose();

  @override
  void addListener(VoidCallback listener) => _player.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _player.removeListener(listener);
}
