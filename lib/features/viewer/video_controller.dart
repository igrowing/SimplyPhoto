import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/video_playback.dart';

/// What a video page shows.
enum VideoState {
  /// The still picture with a play button (VID-1).
  still,

  /// The video is being opened.
  opening,

  /// It runs, nothing covers it (VID-2).
  playing,

  /// It is paused, with its controls.
  paused,
}

/// How far the buttons jump (VID-2).
const Duration videoJump = Duration(seconds: 10);

/// Plays one video at a time (10).
class VideoController extends ChangeNotifier {
  /// Creates the controller. [onEnded] is called at the end of a video, [onFailed] if it cannot be played.
  VideoController({required this._photos, required this._open, required this.onEnded, required this.onFailed});

  static final _log = Logger('VideoController');

  final PhotoRepository _photos;
  final VideoOpener _open;
  int _request = 0;
  bool _disposed = false;

  /// Called when a video reached its end.
  final VoidCallback onEnded;

  /// Called when a video cannot be played (VID-6).
  final VoidCallback onFailed;

  /// The video that is not [VideoState.still].
  PhotoId? get video => _video;
  PhotoId? _video;

  /// What its page shows.
  VideoState get state => _state;
  VideoState _state = VideoState.still;

  /// The opened video, `null` unless it is playing or paused.
  VideoPlayback? get playback => _playback;
  VideoPlayback? _playback;

  /// What the page of [id] shows.
  VideoState stateOf(PhotoId id) => id == _video ? _state : VideoState.still;

  void _set(VideoState state) {
    _state = state;
    if (!_disposed) notifyListeners();
  }

  /// Opens and plays [id] from the beginning.
  Future<void> play(PhotoId id) async {
    await stop();
    final request = ++_request;
    _video = id;
    _set(VideoState.opening);
    VideoPlayback? opened;
    try {
      opened = await _open(await _photos.address(id));
      // Meanwhile the page was turned or the app left.
      if (_disposed || request != _request) return await opened.close();
      _playback = opened..addListener(_onChange);
      await opened.play();
      if (request == _request) _set(VideoState.playing);
    } on Exception catch (e, s) {
      _log.warning('A video cannot be played', e, s);
      if (_disposed || request != _request) return;
      await stop();
      onFailed();
    }
  }

  void _onChange() {
    final playback = _playback;
    if (playback == null) return;
    if (playback.hasFailed) {
      _log.warning('A video broke off');
      unawaited(stop());
      onFailed();
    } else if (playback.isEnded && _state == VideoState.playing) {
      unawaited(stop());
      onEnded();
    }
  }

  /// A tap on the picture pauses or resumes (VID-2, VID-3). Returns whether there was something to do.
  bool toggle() {
    final playback = _playback;
    if (playback == null) return _state == VideoState.opening;
    if (_state == VideoState.playing) {
      _set(VideoState.paused);
      unawaited(playback.pause());
    } else {
      _set(VideoState.playing);
      unawaited(playback.play());
    }
    return true;
  }

  /// Moves by [step], not beyond the ends.
  Future<void> jump(Duration step) async {
    final playback = _playback;
    if (playback != null) await seek(playback.position + step);
  }

  /// Moves to [position], not beyond the ends.
  Future<void> seek(Duration position) async {
    final playback = _playback;
    if (playback == null) return;
    final end = playback.length;
    await playback.seek(
      position < Duration.zero
          ? Duration.zero
          : position > end
          ? end
          : position,
    );
  }

  /// Returns to the still picture.
  Future<void> stop() async {
    _request++;
    final playback = _playback;
    _playback = null;
    if (_state != VideoState.still) {
      _video = null;
      _set(VideoState.still);
    }
    playback?.removeListener(_onChange);
    await playback?.close();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
