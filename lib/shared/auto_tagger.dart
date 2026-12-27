import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/background_work.dart';
import 'package:simplyphoto/platform/device_service.dart';
import 'package:simplyphoto/platform/photo_recognizer.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/shared/app_settings.dart';

/// The notification of a long recognition.
class TaggingNotice {
  /// Creates it. The texts are asked for when they are shown, as the language may change.
  const TaggingNotice(this.service, {required this.text, required this.progressOf});

  /// Shows it.
  final TaskNotice service;

  /// What it says.
  final TaskNoticeText Function() text;

  /// Tells how far the work is.
  final String Function(int done, int total) progressOf;
}

/// Recognizes what is in the photos and stores the words in the library (18).
///
/// One photo after another, each saved at once, so an interruption loses nothing (AUT-8).
class AutoTagger extends ChangeNotifier {
  /// Creates the service. It does nothing before [show] or [checkInBackground].
  ///
  /// [isBusy] says whether a task of the user runs, which goes first. Without [notice], none is shown.
  AutoTagger({
    required this._photos,
    required this._vocabulary,
    required this._recognizer,
    required this._device,
    required this._background,
    required this._settings,
    required this._store,
    required this._isBusy,
    this._notice,
    this._pause = const Duration(seconds: 30),
  }) {
    _wasOn = _settings.recognizesPhotos;
    _settings.addListener(_followSettings);
    _changes = _photos.changes.listen((_) => _wake());
    _cancels = _notice?.service.cancelled.listen(
      // The button may belong to a task of the user.
      (_) => _isBusy() ? null : unawaited(cancel()),
      onError: (Object e, StackTrace s) => _log.warning('The notification cannot report its button', e, s),
    );
  }

  static final _log = Logger('AutoTagger');
  static const _versionKey = 'labels.version';
  static const _failuresKey = 'labels.failures';
  static const _cancelledKey = 'labels.cancelled';
  static const _batch = 50;

  /// How often the progress is told (SET-2).
  static const _tellInterval = Duration(seconds: 2);
  static const _deviceInterval = Duration(seconds: 5);
  static const _busyPause = Duration(seconds: 2);

  final PhotoRepository _photos;
  final LabelVocabulary _vocabulary;
  final PhotoRecognizer _recognizer;
  final DeviceService _device;
  final BackgroundWork _background;
  final AppSettings _settings;
  final SettingsStore _store;
  final TaggingNotice? _notice;
  final bool Function() _isBusy;
  final Duration _pause;

  late final StreamSubscription<void> _changes;
  late final StreamSubscription<void>? _cancels;
  late bool _wasOn;
  Future<void>? _running;
  Timer? _retry;
  bool _isAllowed = false;
  bool _isVisible = false;
  bool _wasShown = false;
  bool _isStopping = false;
  bool _isWokenAgain = false;
  bool _hasNotice = false;
  bool _disposed = false;

  bool _isPrepared = false;
  bool _isCancelled = false;
  int _failures = 0;
  bool _isRestricted = false;

  /// What it is doing now.
  TaggingState get state {
    if (!_settings.recognizesPhotos) return TaggingState.off;
    final isLong = (_progress?.waiting ?? 0) > silentPhotos;
    final needsBackground = _state == TaggingState.scanning || _state == TaggingState.soon;
    return _isRestricted && isLong && needsBackground ? TaggingState.restricted : _state;
  }

  TaggingState _state = TaggingState.soon;

  /// How far it is, `null` until that is known. Counts all photos (AUT-10).
  LabelProgress? get progress => _progress;
  LabelProgress? _progress;

  /// The app is on the screen, and the user started it. An earlier cancelling is over (AUT-10).
  Future<void> show() async {
    _isVisible = true;
    _isAllowed = true;
    if (!_wasShown) {
      _wasShown = true;
      await _store.write(_cancelledKey, 'false');
      _isCancelled = false;
    }
    _wake();
  }

  /// The app has left the screen. What has begun goes on.
  void hide() => _isVisible = false;

  /// Recognizes photos without a screen. Returns whether some are left (AUT-13).
  Future<bool> checkInBackground() async {
    _isAllowed = true;
    _wake();
    await _running;
    return state != TaggingState.off && state != TaggingState.broken && (_progress?.waiting ?? 0) > 0;
  }

  /// Ends the work after the photo that is being looked at.
  void stop() => _isStopping = _running != null;

  /// The user does not want it now. It goes on while the phone is charging (AUT-10).
  Future<void> cancel() async {
    _isCancelled = true;
    await _store.write(_cancelledKey, 'true');
  }

  void _followSettings() {
    final isOn = _settings.recognizesPhotos;
    if (isOn && !_wasOn) {
      // Switching it on again is another try on a phone where it failed.
      _failures = 0;
    }
    _wasOn = isOn;
    notifyListeners();
    _wake();
  }

  void _wake() {
    if (_disposed || !_isAllowed) return;
    if (_running != null) {
      // The run may be past the point where it would notice.
      _isWokenAgain = true;
      return;
    }
    _retry?.cancel();
    _isWokenAgain = false;
    _running = _work().whenComplete(() {
      final wasStopped = _isStopping;
      _isStopping = false;
      _running = null;
      if (_isWokenAgain && !wasStopped) _wake();
    });
  }

  Future<void> _work() async {
    try {
      await _prepare();
      await _recognizeAll();
    }
    // The outer edge of the background task.
    // ignore: avoid_catches_without_on_clauses
    catch (e, s) {
      if (!_disposed) _log.severe('The recognition of photos stopped', e, s);
    } finally {
      await _tell(_recognizer.release);
      await _hideNotice();
    }
  }

  Future<void> _prepare() async {
    if (_isPrepared) return;
    if (await _store.read(_versionKey) != _vocabulary.version) {
      await _photos.forgetLabels();
      await _store.write(_failuresKey, '0');
      await _store.write(_versionKey, _vocabulary.version);
    }
    _failures = int.tryParse(await _store.read(_failuresKey) ?? '') ?? 0;
    if (!_isCancelled) _isCancelled = await _store.read(_cancelledKey) == 'true';
    _isPrepared = true;
  }

  Future<void> _recognizeAll() async {
    if (!_settings.recognizesPhotos) return;
    // The updater tells when it is done.
    if (_photos.isReading) return _become(TaggingState.soon);
    var progress = _progress = await _photos.labelProgress();
    if (progress.waiting == 0) return _become(TaggingState.complete);
    final isLong = progress.waiting > silentPhotos;
    final (sinceTold, sinceChecked) = (Stopwatch()..start(), Stopwatch());
    var isProven = false;
    while (!_disposed) {
      final jobs = await _photos.photosToLabel(_batch);
      if (jobs.isEmpty) break;
      for (final job in jobs) {
        if (!sinceChecked.isRunning || sinceChecked.elapsed > _deviceInterval || _mustPause) {
          final reason = await _reasonToWait(progress.waiting);
          if (reason != null) return _waitFor(reason);
          sinceChecked
            ..reset()
            ..start();
          _become(TaggingState.scanning);
          if (isLong) _showNotice(progress);
        }
        if (!isProven) {
          // If the model ends the whole app, that has to count as well (NFR-7).
          await _store.write(_failuresKey, '${_failures + 1}');
        }
        try {
          final labels = _vocabulary.recognize(await _recognizer.look(job.uri));
          await _photos.saveLabels(job, labels);
          _failures = 0;
          if (!isProven) await _store.write(_failuresKey, '0');
          isProven = true;
        } on UnreadablePhoto catch (e) {
          _log.info('A photo could not be read for the recognition: ${e.reason}');
          if (!isProven) await _store.write(_failuresKey, '$_failures');
          await _photos.countLabelFailure(job);
        } on RecognitionFailed catch (e) {
          _log.warning('The recognition failed: ${e.reason}');
          _failures++;
          isProven = false;
          await _store.write(_failuresKey, '$_failures');
          await _photos.countLabelFailure(job);
        }
        progress = _progress = progress.withOneMore();
        if (sinceTold.elapsed >= _tellInterval) {
          sinceTold.reset();
          notifyListeners();
          if (isLong) _showNotice(progress);
        }
      }
      // Photos may have come, gone or failed meanwhile.
      progress = _progress = await _photos.labelProgress();
    }
    _become(progress.waiting == 0 ? TaggingState.complete : TaggingState.soon);
  }

  /// Whether something happened that must not wait until the device is looked at again.
  bool get _mustPause =>
      _isStopping ||
      _isCancelled ||
      _isBusy() ||
      _photos.isReading ||
      _failures >= mostRecognitionFailures ||
      _settings.recognizesOnlyCharging ||
      !_settings.recognizesPhotos;

  Future<TaggingState?> _reasonToWait(int waiting) async {
    if (_failures >= mostRecognitionFailures) return TaggingState.broken;
    if (!_settings.recognizesPhotos) return TaggingState.off;
    if (_isStopping || _isBusy() || _photos.isReading) return TaggingState.soon;
    final device = await _device.state();
    _isRestricted = device.isBackgroundRestricted;
    return reasonToWait(
      device,
      waiting: waiting,
      onlyCharging: _settings.recognizesOnlyCharging,
      isCancelled: _isCancelled,
    );
  }

  Future<void> _waitFor(TaggingState reason) async {
    _become(reason);
    switch (reason) {
      case TaggingState.soon when !_isStopping && _isBusy():
        _retry = Timer(_busyPause, _wake);
      case TaggingState.charger:
        await _tell(_background.continueWhileCharging);
        _retry = Timer(_pause, _wake);
      case TaggingState.cooling:
        _retry = Timer(_pause, _wake);
      case _:
        break;
    }
  }

  void _become(TaggingState state) {
    if (_state == state || _disposed) return;
    _state = state;
    notifyListeners();
  }

  void _showNotice(LabelProgress progress) {
    final notice = _notice;
    // The system does not let an app without a screen begin one. The notification is shared with the user's tasks.
    if (notice == null || !_hasNotice && !_isVisible || _isBusy()) return;
    _hasNotice = true;
    unawaited(
      _tell(
        () => notice.service.show(
          notice.text(),
          progress: notice.progressOf(progress.done, progress.total),
          done: progress.done,
          total: progress.total,
        ),
      ),
    );
  }

  Future<void> _hideNotice() async {
    if (!_hasNotice) return;
    _hasNotice = false;
    final notice = _notice;
    if (notice != null && !_isBusy()) await _tell(notice.service.hide);
  }

  /// The work goes on without it.
  Future<void> _tell(Future<void> Function() tell) async {
    try {
      await tell();
    } on PlatformException catch (e, s) {
      _log.warning('The system refused a request: ${e.code}', e, s);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _settings.removeListener(_followSettings);
    unawaited(_changes.cancel());
    unawaited(_cancels?.cancel());
    super.dispose();
  }
}
