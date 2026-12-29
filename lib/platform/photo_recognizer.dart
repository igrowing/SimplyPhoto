import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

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

/// Runs the models on photos, on the device (AUT-1, PEO-16).
abstract interface class PhotoRecognizer {
  /// The vector of the photo at [uri], to be compared with those of words.
  ///
  /// Throws [UnreadablePhoto] or [RecognitionFailed].
  Future<Float32List> look(String uri);

  /// The faces in the photo at [uri] that are clear enough (PEO-5).
  ///
  /// Throws [UnreadablePhoto] or [RecognitionFailed].
  Future<List<FoundFace>> findFaces(String uri);

  /// Frees the memory of the models until the next photo.
  Future<void> release();
}

/// [PhotoRecognizer] of Android, with LiteRT.
class AndroidPhotoRecognizer implements PhotoRecognizer {
  /// Creates the recognizer.
  const AndroidPhotoRecognizer();

  static const _channel = MethodChannel('simplyphoto/recognition');
  static const _model = 'assets/labels.tflite';
  static const _faceFinder = 'assets/find_faces.tflite';
  static const _faceComparer = 'assets/compare_faces.tflite';

  @override
  Future<Float32List> look(String uri) => _call('look', {'uri': uri, 'model': _model});

  @override
  Future<List<FoundFace>> findFaces(String uri) async {
    final found = await _call<Map<Object?, Object?>>('findFaces', {'uri': uri, 'model': _faceFinder});
    if (found case {'width': final int width, 'height': final int height, 'faces': final Float32List finds}) {
      final faces = chooseFaces(finds, width: width, height: height);
      if (faces.isEmpty) return const [];
      // The photo is still there from the first call.
      final vectors = await _call<Float32List>('compareFaces', {
        'uri': uri,
        'model': _faceComparer,
        'side': faceSide,
        'places': Float64List.fromList([for (final face in faces) ...face.alignment]),
      });
      if (vectors.length != faces.length * faceVectorLength) throw const RecognitionFailed('wrong number of vectors');
      return [
        for (final (i, face) in faces.indexed)
          FoundFace(
            part: face.partOf(width, height),
            aspectRatio: width / height,
            quality: face.quality,
            vector: vectors.sublist(i * faceVectorLength, (i + 1) * faceVectorLength),
          ),
      ];
    }
    throw const RecognitionFailed('wrong answer');
  }

  static Future<T> _call<T extends Object>(String method, Map<String, Object> arguments) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments) ?? (throw const RecognitionFailed('no answer'));
    } on PlatformException catch (e) {
      throw e.code == 'photo' ? UnreadablePhoto('${e.message}') : RecognitionFailed('${e.message}');
    }
  }

  @override
  Future<void> release() => _channel.invokeMethod('release');
}
