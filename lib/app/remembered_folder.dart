import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// The folder chosen last for a purpose, otherwise that of the camera (ALB-1, FOL-10).
class RememberedFolder {
  /// Creates it. It is kept under [_key].
  const RememberedFolder(this._settings, this._key);

  static final _log = Logger('RememberedFolder');
  static const _camera = PhotoFolder(volume: 'primary', path: 'DCIM/Camera', count: 0);

  final SettingsStore _settings;
  final String _key;

  /// Reads the folder.
  Future<PhotoFolder> read() async => await readChosen() ?? _camera;

  /// Reads the folder, `null` if none was ever chosen.
  Future<PhotoFolder?> readChosen() async {
    final text = await _settings.read(_key);
    if (text == null) return null;
    final at = text.indexOf(':');
    if (at <= 0) {
      _log.warning('A remembered folder is damaged and is not used');
      return null;
    }
    return PhotoFolder(volume: text.substring(0, at), path: text.substring(at + 1), count: 0);
  }

  /// Remembers [folder].
  Future<void> write(PhotoFolder folder) => _settings.write(_key, '${folder.volume}:${folder.path}');
}
