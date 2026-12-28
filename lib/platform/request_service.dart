import 'dart:async';

import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/video_playback.dart';

/// Brings what other apps ask for, and takes the answers to them (25.1).
///
/// Everything but [first] and [later] throws a [PlatformException] if it fails.
abstract interface class RequestService {
  /// What the app was started for, `null` if the user opened it. Asked once.
  Future<AppRequest?> first();

  /// What the app is asked for while it runs. `null` if the user opens it again.
  Stream<AppRequest?> get later;

  /// The content of a small text file.
  Future<String> readText(ForeignFile file);

  /// Hands [photos] to the other app and closes the screen (GAL-33). Throws [TooManyToShare].
  Future<void> answerPhotos(List<PhotoAddress> photos);

  /// Hands [position] to the other app and closes the screen (GAL-34).
  Future<void> answerPosition(GeoPosition position);

  /// Tells the other app that nothing was chosen, and closes the screen.
  Future<void> cancel();

  /// Goes back to the other app. This one stays as it is.
  Future<void> leave();

  /// Lets the app itself bring the library up to date, if it runs beside this screen. Returns whether it did.
  Future<bool> updateApp();

  /// Does that for another screen from now on.
  void answerUpdates(Future<void> Function() update);
}

/// [RequestService] of Android: its intents.
class AndroidRequestService implements RequestService {
  /// Creates it. There is one in the app.
  AndroidRequestService() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'request':
          _later.add(_read(call.arguments));
          return null;
        case 'update' when _update != null:
          await _update?.call();
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
  }

  static const _channel = MethodChannel('simplyphoto/requests');

  final _later = StreamController<AppRequest?>.broadcast();
  Future<void> Function()? _update;

  @override
  Stream<AppRequest?> get later => _later.stream;

  @override
  Future<AppRequest?> first() async => _read(await _channel.invokeMethod<Object>('first'));

  static AppRequest? _read(Object? message) {
    if (message == null) return null;
    if (message is! Map<Object?, Object?>) return const RefusedRequest();
    final action = message['action'];
    if (action == 'open') return null;
    final known = RequestAction.values.asNameMap()[action];
    if (known == null) return const RefusedRequest();
    final types = message['types'];
    return AppRequest.read(
      known,
      link: message['link'] as String?,
      file: _fileFrom(message['file']),
      mimeTypes: [if (types is List<Object?>) ...types.whereType<String>()],
      isMultiple: message['multiple'] == true,
    );
  }

  static ForeignFile? _fileFrom(Object? file) => switch (file) {
    {
      'uri': final String uri,
      'name': final String name,
      'type': final String? type,
      'size': final int? size,
      'volume': final String? volume,
      'path': final String? path,
      'folder': final bool isFolder,
      'readable': final bool isReadable,
    } =>
      ForeignFile(
        uri: uri,
        name: name,
        mimeType: type,
        size: size,
        volume: volume,
        path: path,
        isFolder: isFolder,
        isReadable: isReadable,
        playsAvi: playsAvi,
      ),
    _ => null,
  };

  @override
  Future<String> readText(ForeignFile file) async =>
      await _channel.invokeMethod<String>('readText', file.uri) ?? (throw PlatformException(code: 'empty'));

  @override
  Future<void> answerPhotos(List<PhotoAddress> photos) async {
    try {
      await _channel.invokeMethod<void>('answerPhotos', {
        'uris': [for (final photo in photos) photo.uri],
      });
    } on PlatformException catch (e) {
      if (e.details case final int possible) throw TooManyToShare(possible);
      rethrow;
    }
  }

  @override
  Future<void> answerPosition(GeoPosition position) => _channel.invokeMethod('answerLink', position.link);

  @override
  Future<void> cancel() => _channel.invokeMethod('cancel');

  @override
  Future<void> leave() => _channel.invokeMethod('leave');

  @override
  Future<bool> updateApp() async =>
      await _channel.invokeMethod<bool>('updateApp') ?? (throw PlatformException(code: 'empty'));

  @override
  void answerUpdates(Future<void> Function() update) => _update = update;
}
