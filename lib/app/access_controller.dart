import 'package:flutter/foundation.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/access_service.dart';

/// Knows what the app may see and leads through the questions of the first start (2.1).
class AccessController extends ChangeNotifier {
  /// Creates the controller. [updateLibrary] is called when the access has changed.
  AccessController({required this._access, required this._settings, required this._updateLibrary});

  static const _askedKey = 'access.asked';

  final AccessService _access;
  final SettingsStore _settings;
  final AsyncCallback _updateLibrary;
  AccessState? _state;
  bool _isAsking = false;

  /// What the app may see, `null` until it is known.
  AccessLevel? get level => _state?.level;

  /// Reads the permissions and brings the library up to date (STA-4, PRM-3).
  Future<void> refresh() async {
    // While a question is open the app comes to the front several times.
    if (_isAsking) return;
    _set(await _access.state());
    await _updateLibrary();
  }

  /// Asks at the first start only. Later the user asks for access with a button.
  Future<void> askAtFirstStart(Future<bool> Function() explainAllFiles) async {
    if (await _settings.read(_askedKey) != null) return;
    await ask(explainAllFiles);
    await _settings.write(_askedKey, 'yes');
  }

  /// Asks for everything that is missing. [explainAllFiles] tells why and returns whether the user agrees (PRM-1).
  Future<void> ask(Future<bool> Function() explainAllFiles) async {
    if (_isAsking) return;
    _isAsking = true;
    try {
      final before = await _access.state();
      for (final request in before.missing) {
        switch (request) {
          case AccessRequest.media:
            _set(await _access.requestMedia());
          case AccessRequest.allFiles:
            if (await explainAllFiles()) _set(await _access.openAllFiles());
        }
        await _updateLibraryIfAllowed();
      }
      // On Android 11 and 12 photos can be seen without all-files access too (PRM-4).
      if ((await _access.state()).level == AccessLevel.none && !before.missing.contains(AccessRequest.media)) {
        _set(await _access.requestMedia());
        await _updateLibraryIfAllowed();
      }
    } finally {
      _isAsking = false;
    }
  }

  /// Whether files may be changed. If not, the user is asked once more.
  Future<bool> askForFiles(Future<bool> Function() explainAllFiles) async {
    if ((await _access.state()).canChangeFiles) return true;
    await ask(explainAllFiles);
    return (await _access.state()).canChangeFiles;
  }

  Future<void> _updateLibraryIfAllowed() async {
    // Not awaited to the end: the next question need not wait for all photos.
    if (level != AccessLevel.none) _updateLibrary().ignore();
  }

  void _set(AccessState state) {
    _state = state;
    notifyListeners();
  }
}
