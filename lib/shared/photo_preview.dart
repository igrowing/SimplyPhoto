import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';

const _sizes = [160, 320, 640, 1080];

/// Size of the soft preview every gallery loads first.
const softPreviewSize = 160;

/// Size of the preview the viewer shows until the photo itself is there.
const viewerPreviewSize = 640;

/// A preview of a photo as an image. Valid as long as the file is not modified.
@immutable
class PhotoPreviewImage extends ImageProvider<PhotoPreviewImage> {
  /// Creates a preview whose shorter side has about [size] pixels.
  const PhotoPreviewImage({required this.photos, required this.id, required this.modified, required this.size});

  /// Where the preview comes from.
  final PhotoRepository photos;

  /// The photo.
  final PhotoId id;

  /// Modification time of the file.
  final int modified;

  /// Pixels of the shorter side.
  final int size;

  @override
  Future<PhotoPreviewImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(PhotoPreviewImage key, ImageDecoderCallback decode) {
    late final _PreviewCompleter completer;
    return completer = _PreviewCompleter(codec: _load(decode, isWanted: () => completer.isWanted));
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode, {required bool Function() isWanted}) async {
    while (true) {
      try {
        return await decode(await ui.ImmutableBuffer.fromUint8List(await photos.preview(id, size, isWanted: isWanted)));
      } on PreviewUnwanted {
        // The photo came into view again just now.
        if (isWanted()) continue;
        // The next one who needs it asks anew. Nobody waits for this answer.
        PaintingBinding.instance.imageCache.evict(this);
        return Completer<ui.Codec>().future;
      }
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoPreviewImage && other.id == id && other.modified == modified && other.size == size;

  @override
  int get hashCode => Object.hash(id, modified, size);
}

/// Knows whether a widget still waits for the image.
class _PreviewCompleter extends MultiFrameImageStreamCompleter {
  _PreviewCompleter({required super.codec}) : super(scale: 1);

  /// The first listener is the image cache, which waits for every image.
  ImageStreamListener? _cache;
  int _others = 0;

  bool get isWanted => _others > 0;

  @override
  void addListener(ImageStreamListener listener) {
    if (_cache == null) {
      _cache = listener;
    } else {
      _others++;
    }
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    if (listener != _cache) _others--;
    super.removeListener(listener);
  }
}

/// Shows a photo cropped to a square of [side]: a soft preview first, then a sharp one (GAL-6).
class PhotoPreview extends StatelessWidget {
  /// Creates the preview of [entry].
  const PhotoPreview({required this.photos, required this.entry, required this.side, super.key});

  /// Where the preview comes from.
  final PhotoRepository photos;

  /// The photo.
  final PhotoEntry entry;

  /// Width and height in logical pixels.
  final double side;

  @override
  Widget build(BuildContext context) {
    final pixels = side * MediaQuery.devicePixelRatioOf(context);
    final sharp = _sizes.firstWhere((size) => size >= pixels * 0.9, orElse: () => _sizes.last);
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (sharp > softPreviewSize) _image(softPreviewSize, (_, _, _) => const SizedBox.shrink()),
          _image(sharp, (_, _, _) => Icon(Icons.broken_image_outlined, color: colors.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _image(int size, ImageErrorWidgetBuilder onError) => Image(
    image: PhotoPreviewImage(photos: photos, id: entry.id, modified: entry.modified, size: size),
    fit: BoxFit.cover,
    excludeFromSemantics: true,
    gaplessPlayback: true,
    errorBuilder: onError,
  );
}

/// The previews of a photo over each other, the sharpest on top. They fill the space, cropped if its shape differs.
class PhotoLayers extends StatelessWidget {
  /// Creates the layers.
  const PhotoLayers({required this.photos, required this.id, required this.modified, super.key});

  /// Where the previews come from.
  final PhotoRepository photos;

  /// The photo.
  final PhotoId id;

  /// Modification time of the file.
  final int modified;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (final size in const [softPreviewSize, viewerPreviewSize])
        Image(
          image: PhotoPreviewImage(photos: photos, id: id, modified: modified, size: size),
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
    ],
  );
}
