import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';

/// The part of a photo that shows a face (PEO-6). Valid as long as the file is not modified.
@immutable
class FaceImage extends ImageProvider<FaceImage> {
  /// Creates the picture of [face] with a side of about [size] pixels.
  const FaceImage({required this.photos, required this.face, required this.size});

  /// Longest side of a photo that has to be read as a whole.
  static const _wholeSide = 1600;

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// Which part of which photo.
  final FacePicture face;

  /// Pixels of the side.
  final int size;

  @override
  Future<FaceImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(FaceImage key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    final FacePicture(:photo, :part) = face;
    final cut = await photos.imagePart(photo.id, part, maxPixels: size);
    if (cut != null) return ImageInfo(image: await _decode(cut));
    // The format does not allow to read a part.
    final whole = await _decode(await photos.screenImage(photo.id, maxWidth: _wholeSide, maxHeight: _wholeSide));
    final recorder = ui.PictureRecorder();
    final side = size.toDouble();
    Canvas(recorder).drawImageRect(
      whole,
      Rect.fromLTRB(
        part.left * whole.width,
        part.top * whole.height,
        part.right * whole.width,
        part.bottom * whole.height,
      ),
      Rect.fromLTWH(0, 0, side, side),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      return ImageInfo(image: await picture.toImage(size, size));
    } finally {
      picture.dispose();
      whole.dispose();
    }
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  @override
  bool operator ==(Object other) => other is FaceImage && other.face == face && other.size == size;

  @override
  int get hashCode => Object.hash(face, size);
}

/// A face in a square of [side].
class FaceView extends StatelessWidget {
  /// Shows [face].
  const FaceView({required this.photos, required this.face, required this.side, super.key});

  static const _sizes = [160, 320, 640];

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// Which face.
  final FacePicture face;

  /// Width and height in logical pixels.
  final double side;

  @override
  Widget build(BuildContext context) {
    final pixels = side * MediaQuery.devicePixelRatioOf(context);
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Image(
        image: FaceImage(
          photos: photos,
          face: face,
          size: _sizes.firstWhere((size) => size >= pixels * 0.9, orElse: () => _sizes.last),
        ),
        width: side,
        height: side,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(Icons.person_outline, size: side / 2, color: colors.onSurfaceVariant),
      ),
    );
  }
}
