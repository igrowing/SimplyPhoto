import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/video_playback.dart';

const _channel = MethodChannel('simplyphoto/video');

/// The opened videos by their number.
final _opened = <int, _AppPlayback>{};

/// Opens [video] with the players of the app, for what the player of the system cannot play: MPEG-1 and AVI. Returns
/// `null` if it is neither.
///
/// Throws a [PlatformException] if the file cannot be read or played.
Future<VideoPlayback?> openAppVideo(PhotoAddress video) async {
  final answer = await _channel.invokeMapMethod<String, Object?>('open', video.uri);
  if (answer == null) return null;
  if (answer case {'id': final int id, 'length': final int length, 'aspect': final double aspect}) {
    _channel.setMethodCallHandler(_onCall);
    return _opened[id] = _AppPlayback(
      id,
      length: Duration(milliseconds: length),
      aspect: aspect,
    );
  }
  throw const FormatException('Unexpected values of a video');
}

Future<void> _onCall(MethodCall call) async {
  if (call.arguments case {
    'id': final int id,
    'position': final int position,
    'playing': final bool isPlaying,
    'ended': final bool isEnded,
    'failed': final bool hasFailed,
  }) {
    _opened[id]?._update(
      position: Duration(milliseconds: position),
      isPlaying: isPlaying,
      isEnded: isEnded,
      hasFailed: hasFailed,
    );
  } else {
    throw FormatException('Unexpected state of a video', call.method);
  }
}

class _AppPlayback extends ChangeNotifier implements VideoPlayback {
  _AppPlayback(this._id, {required this.length, required this.aspect});

  final int _id;

  @override
  final Duration length;

  @override
  final double aspect;

  @override
  Duration get position => _position;
  Duration _position = Duration.zero;

  @override
  bool get isPlaying => _isPlaying;
  bool _isPlaying = false;

  @override
  bool get isEnded => _isEnded;
  bool _isEnded = false;

  @override
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  void _update({required Duration position, required bool isPlaying, required bool isEnded, required bool hasFailed}) {
    _position = position;
    _isPlaying = isPlaying;
    _isEnded = isEnded;
    _hasFailed = hasFailed;
    notifyListeners();
  }

  @override
  Widget buildPicture() => Texture(textureId: _id);

  Future<void> _call(String method) => _channel.invokeMethod(method, {'id': _id});

  @override
  Future<void> play() => _call('play');

  @override
  Future<void> pause() => _call('pause');

  @override
  Future<void> setSpeed(double speed) => _channel.invokeMethod('speed', {'id': _id, 'speed': speed});

  @override
  Future<void> seek(Duration position) {
    // At once, so that a second jump starts from here.
    _position = position;
    _isEnded = false;
    notifyListeners();
    return _channel.invokeMethod('seek', {'id': _id, 'position': position.inMilliseconds});
  }

  @override
  Future<void> close() async {
    if (_opened.remove(_id) == null) return;
    dispose();
    await _call('close');
  }
}
