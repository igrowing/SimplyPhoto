import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/video_playback.dart';

/// Plays the clip inside a motion photo (9.7).
class MotionController extends ChangeNotifier {
  /// Creates the controller. [onFailed] is called if a clip cannot be played (VIE-35).
  MotionController({required this._photos, required this._open, required this.onFailed});

  static final _log = Logger('MotionController');

  final PhotoRepository _photos;
  final VideoOpener _open;
  int _request = 0;
  bool _disposed = false;
  bool _isHeld = false;

  /// The way back to the beginning. A player may tell its end more than once.
  bool _isRepeating = false;

  /// Called when a clip cannot be played.
  final VoidCallback onFailed;

  /// The photo whose clip is wanted, `null` if none.
  PhotoId? get photo => _photo;
  PhotoId? _photo;

  /// The clip while it plays.
  VideoPlayback? get playback => _playback;
  VideoPlayback? _playback;

  /// Plays the clip of [id]: again and again while a finger holds the photo (VIE-32), otherwise once (VIE-33).
  Future<void> play(PhotoId id, {required bool isHeld}) async {
    await stop();
    final request = ++_request;
    _photo = id;
    _isHeld = isHeld;
    VideoPlayback? opened;
    try {
      final clip = await _photos.motionClip(id);
      if (clip == null) throw const FormatException('There is no clip in the photo');
      final address = await _photos.address(id);
      if (_disposed || request != _request) return;
      opened = await _open(address, clip: clip);
      // The finger is gone already.
      if (_disposed || request != _request) return await opened.close();
      _playback = opened..addListener(_onChange);
      await opened.play();
      if (!_disposed && request == _request) notifyListeners();
    } on Exception catch (e, s) {
      _log.warning('A clip cannot be played', e, s);
      if (_disposed || request != _request) return;
      await stop();
      onFailed();
    }
  }

  void _onChange() {
    final playback = _playback;
    if (playback == null) return;
    if (playback.hasFailed) {
      _log.warning('A clip broke off');
      unawaited(stop());
      onFailed();
    } else if (playback.isEnded) {
      unawaited(_isHeld ? _repeat(playback) : stop());
    }
  }

  Future<void> _repeat(VideoPlayback playback) async {
    if (_isRepeating) return;
    _isRepeating = true;
    try {
      await playback.seek(Duration.zero);
      if (playback == _playback) await playback.play();
    } on Exception catch (e, s) {
      _log.warning('A clip cannot be repeated', e, s);
      await stop();
    } finally {
      _isRepeating = false;
    }
  }

  /// The finger that held the photo is gone. A clip started from the menu goes on.
  void release() {
    if (_isHeld) unawaited(stop());
  }

  /// Shows the photo again.
  Future<void> stop() async {
    _request++;
    final playback = _playback;
    _playback = null;
    _photo = null;
    _isHeld = false;
    if (playback == null) return;
    playback.removeListener(_onChange);
    if (!_disposed) notifyListeners();
    await playback.close();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
