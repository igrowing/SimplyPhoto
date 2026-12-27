import 'dart:typed_data';

import 'package:flutter/services.dart';

/// The recognition itself failed, not the photo.
class RecognitionFailed implements Exception {
  /// Creates the exception with the [reason] for the log.
  const RecognitionFailed(this.reason);

  /// Technical reason.
  final String reason;

  @override
  String toString() => 'RecognitionFailed: $reason';
}

/// A photo could not be decoded for the recognition.
class UnreadablePhoto implements Exception {
  /// Creates the exception with the [reason] for the log.
  const UnreadablePhoto(this.reason);

  /// Technical reason. Holds no path.
  final String reason;

  @override
  String toString() => 'UnreadablePhoto: $reason';
}

/// Runs the image model on photos, on the device (AUT-1).
abstract interface class PhotoRecognizer {
  /// The vector of the photo at [uri], to be compared with those of words.
  ///
  /// Throws [UnreadablePhoto] or [RecognitionFailed].
  Future<Float32List> look(String uri);

  /// Frees the memory of the model until the next photo.
  Future<void> release();
}

/// [PhotoRecognizer] of Android, with LiteRT.
class AndroidPhotoRecognizer implements PhotoRecognizer {
  /// Creates the recognizer.
  const AndroidPhotoRecognizer();

  static const _channel = MethodChannel('simplyphoto/recognition');
  static const _model = 'assets/labels.tflite';

  @override
  Future<Float32List> look(String uri) async {
    try {
      final vector = await _channel.invokeMethod<Float32List>('look', {'uri': uri, 'model': _model});
      return vector ?? (throw const RecognitionFailed('no answer'));
    } on PlatformException catch (e) {
      throw e.code == 'photo' ? UnreadablePhoto('${e.message}') : RecognitionFailed('${e.message}');
    }
  }

  @override
  Future<void> release() => _channel.invokeMethod('release');
}
