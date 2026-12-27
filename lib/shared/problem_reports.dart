import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/problem_source.dart';

/// Keeps reports of crashes on the phone. Only the user can pass one on (STA-6 to STA-8).
class ProblemReports extends ChangeNotifier {
  /// Creates the service on top of [_source].
  ProblemReports(this._source);

  static final _log = Logger('ProblemReports');
  static const _stateFile = 'state.json';

  final ProblemSource _source;
  final _reports = <String, ProblemReport>{};
  Future<void>? _loading;
  bool _isRecording = false;
  bool _hasRecorded = false;
  var _state = (offered: 0, exits: 0, app: '');

  /// The reports, newest first.
  List<ProblemReport> get reports => [..._reports.values]..sort((a, b) => b.time.compareTo(a.time));

  /// Notices errors that nobody handled. They do not end the app.
  void watch() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      if (!details.silent) unawaited(record(details.exception, details.stack ?? StackTrace.empty));
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      _log.severe('An error was not handled', error, stack);
      unawaited(record(error, stack));
      return true;
    };
  }

  /// Version of the app, such as `1.2.3`. The build number, which a report has too, is only for us (ABO-2).
  Future<String> appVersion() async => (await _source.phone()).app.split(' ').first;

  /// Reads the reports, and what the system knows about earlier ends of the app.
  Future<void> load() => _loading ??= _guarded('read', () async {
    final files = {...await _source.readFiles()};
    _readState(files.remove(_stateFile));
    for (final MapEntry(key: name, value: text) in files.entries) {
      try {
        _reports[name] = ProblemReport.decode(text);
      } on FormatException catch (e, s) {
        // The phone may have been switched off while it was written.
        _log.warning('A report is damaged', e, s);
        await _source.deleteFile(name);
      }
    }
    final phone = await _source.phone();
    await _addExits(phone);
    await _setState((offered: _state.offered, exits: _state.exits, app: phone.app));
    await _forgetOldest();
    notifyListeners();
  });

  Future<void> _addExits(PhoneInfo phone) async {
    final exits = await _source.exitsAfter(DateTime.fromMillisecondsSinceEpoch(_state.exits));
    for (final (:time, :isNative, :description, :trace) in exits) {
      final (:error, trace: text) = isNative
          ? _nativeCrash(trace)
          // What follows names what the app was doing.
          : (
              error: 'Not responding: ${description?.split('(').first.trim() ?? ''}',
              trace: mainThreadOf(utf8.decode(trace ?? const [], allowMalformed: true)),
            );
      await _add(
        ProblemReport(
          time: time,
          kind: isNative ? ProblemKind.crash : ProblemKind.notResponding,
          error: error,
          trace: text,
          // The app may have been updated since.
          app: _state.app.isEmpty ? phone.app : _state.app,
          system: phone.system,
          phone: phone.phone,
        ),
      );
      if (time.millisecondsSinceEpoch > _state.exits) {
        _state = (offered: _state.offered, exits: time.millisecondsSinceEpoch, app: _state.app);
      }
    }
  }

  static NativeCrash _nativeCrash(Uint8List? trace) {
    try {
      return readNativeCrash(trace ?? Uint8List(0));
    } on FormatException catch (e, s) {
      _log.warning('The trace of a crash could not be read', e, s);
      return readNativeCrash(Uint8List(0));
    }
  }

  /// Keeps an error that did not end the app. One in each run is enough, as others may follow from it.
  Future<void> record(Object error, StackTrace stack) async {
    if (_isRecording || _hasRecorded) return;
    _isRecording = true;
    await load();
    await _guarded('kept', () async {
      final (:app, :system, :phone) = await _source.phone();
      final report = ProblemReport(
        time: DateTime.now(),
        kind: ProblemKind.error,
        error: safeError(error, code: error is PlatformException ? error.code : null),
        trace: '$stack',
        app: app,
        system: system,
        phone: phone,
      );
      if (_reports.values.any(report.isSameProblem)) return;
      _hasRecorded = true;
      await _add(report);
      await _forgetOldest();
      notifyListeners();
    });
    _isRecording = false;
  }

  /// The newest crash that the user was not told about yet. It is returned only once (STA-7).
  Future<ProblemReport?> takeNewCrash() async {
    await load();
    final report = reports.where((report) => report.kind.closedApp).firstOrNull;
    if (report == null || report.time.millisecondsSinceEpoch <= _state.offered) return null;
    await _guarded(
      'marked',
      () => _setState((offered: report.time.millisecondsSinceEpoch, exits: _state.exits, app: _state.app)),
    );
    return report;
  }

  /// Removes a report. Returns whether that worked.
  Future<bool> delete(ProblemReport report) async {
    final isDone = await _guarded('deleted', () => _remove(report));
    notifyListeners();
    return isDone;
  }

  Future<void> _remove(ProblemReport report) async {
    final name = _reports.keys.where((name) => identical(_reports[name], report)).firstOrNull;
    if (name == null) return;
    await _source.deleteFile(name);
    _reports.remove(name);
  }

  Future<void> _add(ProblemReport report) async {
    var number = report.time.millisecondsSinceEpoch;
    while (_reports.containsKey('$number.json')) {
      number++;
    }
    await _source.writeFile('$number.json', report.encode());
    _reports['$number.json'] = report;
  }

  Future<void> _forgetOldest() async {
    while (_reports.length > mostReports) {
      final oldest = reports.reversed;
      // A crash is worth more than an error the user may not even have noticed.
      await _remove(oldest.where((report) => !report.kind.closedApp).firstOrNull ?? oldest.first);
    }
  }

  void _readState(String? text) {
    if (text == null) return;
    try {
      if (jsonDecode(text) case {'offered': final int offered, 'exits': final int exits, 'app': final String app}) {
        _state = (offered: offered, exits: exits, app: app);
        return;
      }
      throw const FormatException('Unexpected content');
    } on FormatException catch (e, s) {
      _log.warning('It is not known which crashes were reported', e, s);
    }
  }

  Future<void> _setState(({int offered, int exits, String app}) state) async {
    _state = state;
    final text = jsonEncode({'offered': state.offered, 'exits': state.exits, 'app': state.app});
    await _source.writeFile(_stateFile, text);
  }

  /// A failure here must not lead to another report.
  Future<bool> _guarded(String action, Future<void> Function() work) async {
    try {
      await work();
      return true;
    } on Exception catch (e, s) {
      _log.severe('Reports could not be $action', e, s);
      return false;
    }
  }
}
