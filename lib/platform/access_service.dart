import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

/// Reports and asks for permissions.
abstract interface class AccessService {
  /// The permissions now.
  Future<AccessState> state();

  /// Shows the system's question for photos and videos, or its settings page if the system no longer asks.
  Future<AccessState> requestMedia();

  /// Opens the system page for all-files access. Completes when the user returns.
  Future<AccessState> openAllFiles();
}

/// [AccessService] of Android.
class AndroidAccessService implements AccessService {
  /// Creates the service.
  const AndroidAccessService();

  static const _channel = MethodChannel('simplyphoto/access');

  @override
  Future<AccessState> state() => _call('state');

  @override
  Future<AccessState> requestMedia() => _call('requestMedia');

  @override
  Future<AccessState> openAllFiles() => _call('openAllFiles');

  Future<AccessState> _call(String method) async {
    final answer = await _channel.invokeMapMethod<String, Object>(method);
    if (answer case {
      'sdk': final int sdk,
      'storage': final bool storage,
      'images': final bool images,
      'videos': final bool videos,
      'selectedOnly': final bool selectedOnly,
      'allFiles': final bool allFiles,
    }) {
      return AccessState(
        sdk: sdk,
        storage: storage,
        images: images,
        videos: videos,
        selectedOnly: selectedOnly,
        allFiles: allFiles,
      );
    }
    throw FormatException('Unexpected answer to $method');
  }
}
