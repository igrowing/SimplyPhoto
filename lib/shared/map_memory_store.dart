import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// Reads and keeps what the map picker remembers (MAP-25).
class MapMemoryStore {
  /// Creates it.
  const MapMemoryStore(this._store);

  static final _log = Logger('MapMemoryStore');
  static const _key = 'mapPicker';

  final SettingsStore _store;

  /// What was remembered. A damaged memory is logged and not used.
  Future<MapMemory> read() async {
    try {
      final text = await _store.read(_key);
      if (text != null) return MapMemory.decode(text);
    } on FormatException catch (e, s) {
      _log.warning('The memory of the map picker is damaged and is not used', e, s);
    }
    return const MapMemory();
  }

  /// Remembers [memory].
  Future<void> write(MapMemory memory) => _store.write(_key, memory.encode());
}
