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

  /// How fast the video plays while no finger holds on it (VID-9).
  double get speed => _speed;
  double _speed = videoSpeeds.first;

  /// What the user chose. It holds for the next videos too, but not in a slideshow.
  double _chosenSpeed = videoSpeeds.first;

  /// Whether a finger holds on the video, which plays faster meanwhile (VID-10).
  bool get isHeld => _isHeld;
  bool _isHeld = false;

  /// Where videos go on, as far as that was looked up (VID-13).
  final _places = <PhotoId, Duration?>{};

  /// Whether the place of the open video is remembered when it stops.
  bool _isRemembered = false;

  /// Where the video [id] goes on when it is played, `null` for its beginning.
  Duration? placeOf(PhotoId id) => _places[id];

  /// What the page of [id] shows.
  VideoState stateOf(PhotoId id) => id == _video ? _state : VideoState.still;

  void _set(VideoState state) {
    _state = state;
    if (!_disposed) notifyListeners();
  }

  /// Finds out where the video [id] goes on, for its page.
  Future<void> look(PhotoId id) async {
    if (_places.containsKey(id)) return;
    try {
      final place = await _photos.stoppedAt(id);
      // It may have been played meanwhile.
      if (_disposed || _places.containsKey(id)) return;
      _places[id] = place;
      notifyListeners();
    } on Exception catch (e, s) {
      _log.warning('The place in a video is not known', e, s);
    }
  }

  /// Opens and plays [id] from where it was stopped. In a slideshow it plays from its beginning at the usual speed.
  Future<void> play(PhotoId id, {required bool isSlideshow}) async {
    await stop();
    final request = ++_request;
    _video = id;
    _set(VideoState.opening);
    VideoPlayback? opened;
    try {
      if (!isSlideshow) await look(id);
      opened = await _open(await _photos.address(id));
      // Meanwhile the page was turned or the app left.
      if (_disposed || request != _request) return await opened.close();
      _playback = opened..addListener(_onChange);
      _speed = isSlideshow ? videoSpeeds.first : _chosenSpeed;
      if (_speed != videoSpeeds.first) await opened.setSpeed(_speed);
      // Stopped meanwhile, which closed it.
      if (request != _request) return;
      final place = isSlideshow ? null : placeToResume(placeOf(id) ?? Duration.zero, length: opened.length);
      if (place != null) await opened.seek(place);
      if (request != _request) return;
      _isRemembered = !isSlideshow;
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
      // Going on from there would fail again.
      _isRemembered = false;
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

  /// Chooses the next speed (VID-9).
  Future<void> changeSpeed() async {
    _speed = _chosenSpeed = nextVideoSpeed(_speed);
    notifyListeners();
    await _playback?.setSpeed(_speed);
  }

  /// Plays faster while a finger holds on the picture (VID-10). Does nothing unless the video is playing.
  Future<void> hold({required bool isHeld}) async {
    final playback = _playback;
    if (playback == null || isHeld == _isHeld || isHeld && _state != VideoState.playing) return;
    _isHeld = isHeld;
    notifyListeners();
    await playback.setSpeed(isHeld ? heldVideoSpeed(_speed) : _speed);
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
    final (playback, video) = (_playback, _video);
    _playback = null;
    _isHeld = false;
    final isRemembered = _isRemembered;
    _isRemembered = false;
    Future<void>? saved;
    if (isRemembered && playback != null && video != null) {
      final place = playback.isEnded ? null : placeToResume(playback.position, length: playback.length);
      _places[video] = place;
      saved = _save(video, place);
    }
    if (_state != VideoState.still) {
      _video = null;
      _set(VideoState.still);
    }
    playback?.removeListener(_onChange);
    await playback?.close();
    await saved;
  }

  Future<void> _save(PhotoId id, Duration? place) async {
    try {
      await _photos.saveStoppedAt(id, place);
    } on Exception catch (e, s) {
      _log.warning('The place in a video cannot be remembered', e, s);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
