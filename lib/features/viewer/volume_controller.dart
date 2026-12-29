import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:simplyphoto/platform/photo_actions.dart';

/// Changes the phone's volume while a finger moves up or down on a video (VID-11). The value is the volume to be shown,
/// from 0 to 1, or `null` while there is nothing to show.
class VolumeController extends ValueNotifier<double?> {
  /// Creates the controller. The volume stays in view for [_rest] after the finger was lifted.
  VolumeController(this._actions, {this._rest = const Duration(milliseconds: 800)}) : super(null);

  static final _log = Logger('VolumeController');

  final PhotoActions _actions;
  final Duration _rest;
  Timer? _hide;

  /// Counts the movements, as the phone may answer after the next one began.
  int _movement = 0;
  double? _from;
  double _moved = 0;
  bool _isOver = false;
  bool _disposed = false;

  /// A finger begins to move.
  Future<void> begin() async {
    _hide?.cancel();
    final movement = ++_movement;
    _from = null;
    _moved = 0;
    _isOver = false;
    try {
      final from = await _actions.volume();
      if (_disposed || movement != _movement) return;
      _from = from;
      _follow();
    } on PlatformException catch (e, s) {
      _log.warning('The volume is not known', e, s);
    }
  }

  /// The finger is [by] above where it began. 1 is the way from silence to the loudest.
  void move(double by) {
    _moved = by;
    _follow();
  }

  /// The finger was lifted.
  void end() {
    _isOver = true;
    _hideSoon();
  }

  void _follow() {
    final from = _from;
    if (from == null) return;
    final volume = (from + _moved).clamp(0.0, 1.0);
    if (volume != value) {
      value = volume;
      unawaited(_set(volume));
    }
    if (_isOver) _hideSoon();
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(_rest, () => value = null);
  }

  Future<void> _set(double volume) async {
    try {
      await _actions.setVolume(volume);
    } on PlatformException catch (e, s) {
      _log.warning('The volume cannot be changed', e, s);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _hide?.cancel();
    super.dispose();
  }
}
