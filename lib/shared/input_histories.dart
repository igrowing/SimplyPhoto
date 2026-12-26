import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// The last values typed into text fields, for each field by its name (14.4).
class InputHistories {
  /// Creates the service.
  InputHistories(this._store);

  static final _log = Logger('InputHistories');

  final SettingsStore _store;
  final _known = <String, InputHistory>{};

  static String _key(String field) => 'history.$field';

  /// The history of [field].
  Future<InputHistory> of(String field) async {
    if (_known[field] case final history?) return history;
    var history = const InputHistory();
    try {
      final text = await _store.read(_key(field));
      if (text != null) history = InputHistory.decode(text);
    } on FormatException catch (e, s) {
      _log.warning('The history of a field is damaged and is not used', e, s);
    }
    return _known.putIfAbsent(field, () => history);
  }

  Future<void> _change(String field, InputHistory Function(InputHistory history) change) async {
    final history = change(await of(field));
    _known[field] = history;
    await _store.write(_key(field), history.encode());
  }

  /// Remembers that [value] was entered in [field] (HIS-1).
  Future<void> add(String field, String value) => _change(field, (history) => history.adding(value));

  /// Forgets [value] (HIS-3).
  Future<void> remove(String field, String value) => _change(field, (history) => history.removing(value));

  /// Forgets everything entered in [field] (HIS-3).
  Future<void> clear(String field) => _change(field, (_) => const InputHistory());
}
