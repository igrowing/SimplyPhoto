import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/photo_preview.dart';

/// How a photo lies on the screen.
@immutable
class PhotoView {
  /// Creates a view.
  const PhotoView({this.zoom = 1, this.x = 0, this.y = 0, this.angle = 0});

  /// 1 if the photo fits the screen.
  final double zoom;

  /// Distance of its centre from that of the screen.
  final double x;

  /// Distance of its centre from that of the screen.
  final double y;

  /// How far it is turned, in radians clockwise.
  final double angle;

  /// Whether the photo is larger than the screen.
  bool get isZoomed => zoom > 1.01;

  @override
  bool operator ==(Object other) =>
      other is PhotoView && other.zoom == zoom && other.x == x && other.y == y && other.angle == angle;

  @override
  int get hashCode => Object.hash(zoom, x, y, angle);
}

/// Largest side of a photo as it is first loaded. More is read in parts when zoomed (VIE-3).
const _maxScreenPixels = 3200;

/// Largest side if the format cannot be read in parts.
const _maxWholePixels = 4096;

/// The whole photo in the resolution of the screen, or an animation (VIE-3 to VIE-5).
@immutable
class ScreenPhotoImage extends ImageProvider<ScreenPhotoImage> {
  /// Creates an image with at most [pixels] on its longer side.
  const ScreenPhotoImage({required this.photos, required this.id, required this.modified, required this.pixels});

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// The photo.
  final PhotoId id;

  /// Modification time of the file.
  final int modified;

  /// Pixels of the longer side.
  final int pixels;

  @override
  Future<ScreenPhotoImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ScreenPhotoImage key, ImageDecoderCallback decode) {
    final frames = _Frames();
    return _ScreenPhotoCompleter(codec: _load(decode, frames), frames: frames);
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode, _Frames frames) async {
    final bytes = await photos.animation(id) ?? await photos.screenImage(id, maxWidth: pixels, maxHeight: pixels);
    final codec = await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    frames.count = codec.frameCount;
    return codec;
  }

  @override
  bool operator ==(Object other) =>
      other is ScreenPhotoImage && other.id == id && other.modified == modified && other.pixels == pixels;

  @override
  int get hashCode => Object.hash(id, modified, pixels);
}

/// How many pictures a file has. Known before the first of them is shown.
class _Frames {
  int count = 1;
}

/// Also tells whether the photo is an animation.
class _ScreenPhotoCompleter extends MultiFrameImageStreamCompleter {
  _ScreenPhotoCompleter({required super.codec, required this._frames}) : super(scale: 1);

  final _Frames _frames;

  bool get isAnimation => _frames.count > 1;
}

/// One photo, turned, zoomed and moved as [view] says: first its preview, then sharp, and when zoomed the visible part
/// in full resolution (VIE-3).
class PhotoPage extends StatefulWidget {
  /// Creates the page.
  const PhotoPage({
    required this.photos,
    required this.entry,
    required this.view,
    required this.slide,
    required this.isCurrent,
    required this.onAspect,
    required this.wrap,
    this.playedAspect,
    super.key,
  });

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// The photo.
  final PhotoEntry entry;

  /// How it lies on the screen.
  final ValueListenable<PhotoView> view;

  /// How a slideshow moves it, on top of [view]. An animation stays still (VIE-36).
  final ValueListenable<SlidePose> slide;

  /// Whether this page is shown, not a neighbour of it.
  final bool isCurrent;

  /// Called with width / height as soon as it is known.
  final ValueChanged<double> onAspect;

  /// Width / height of the video that is played on this page. Used if there is no still picture to tell it (VID-8).
  final double? playedAspect;

  /// Puts something around the picture, such as the flight from the gallery.
  final Widget Function(Widget picture) wrap;

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<PhotoPage> {
  static final _log = Logger('PhotoPage');

  final _streams = <int, (ImageStream, ImageStreamListener)>{};
  double? _aspect;
  int _sharpness = 0;
  int? _sharpPixels;
  bool _isAnimation = false;
  bool _hasFailed = false;
  bool _isWhole = false;
  Timer? _rest;
  int _request = 0;
  ui.Image? _part;
  PhotoPart? _partPlace;

  @override
  void initState() {
    super.initState();
    widget.view.addListener(_onView);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(PhotoPage old) {
    super.didUpdateWidget(old);
    if (old.view != widget.view) {
      old.view.removeListener(_onView);
      widget.view.addListener(_onView);
    }
    if (old.entry.modified != widget.entry.modified) {
      _sharpness = 0;
      _hasFailed = false;
      _dropPart();
      _follow();
    }
    if (!widget.isCurrent) _dropPart();
    final played = widget.playedAspect;
    if (_aspect == null && played != null) {
      _aspect = played;
      widget.onAspect(played);
    }
  }

  @override
  void dispose() {
    widget.view.removeListener(_onView);
    for (final (stream, listener) in _streams.values) {
      stream.removeListener(listener);
    }
    _dropPart();
    super.dispose();
  }

  ImageProvider _preview(int size) =>
      PhotoPreviewImage(photos: widget.photos, id: widget.entry.id, modified: widget.entry.modified, size: size);

  ScreenPhotoImage get _sharp => ScreenPhotoImage(
    photos: widget.photos,
    id: widget.entry.id,
    modified: widget.entry.modified,
    pixels: _isWhole ? _maxWholePixels : math.min(_maxScreenPixels, View.of(context).physicalSize.longestSide.round()),
  );

  /// Learns the shape of the photo from the first picture there is. The gallery's preview is there at once.
  void _follow() {
    _listen(1, _preview(softPreviewSize));
    _listen(2, _sharp);
  }

  void _listen(int sharpness, ImageProvider provider) {
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final before = _streams[sharpness];
    if (before != null && before.$1.key == stream.key) return;
    final listener = ImageStreamListener(
      (info, isSynchronous) {
        final (width, height) = (info.image.width, info.image.height);
        info.dispose();
        if (sharpness < _sharpness) return;
        void use() {
          _sharpness = sharpness;
          _aspect = width / height;
          if (sharpness != 2) return;
          _sharpPixels = math.max(width, height);
          _isAnimation = switch (stream.completer) {
            _ScreenPhotoCompleter(:final isAnimation) => isAnimation,
            _ => false,
          };
        }

        // An animation reports each of its frames.
        if (_sharpness == sharpness && _aspect == width / height && (sharpness == 1 || _sharpPixels != null)) return;
        isSynchronous ? use() : setState(use);
        widget.onAspect(width / height);
      },
      onError: (error, _) {
        if (sharpness != 2) return;
        _log.warning('A photo cannot be shown sharp: $error');
        if (mounted) setState(() => _hasFailed = true);
      },
    );
    stream.addListener(listener);
    before?.$1.removeListener(before.$2);
    _streams[sharpness] = (stream, listener);
  }

  void _onView() {
    _rest?.cancel();
    if (!widget.isCurrent) return;
    if (!widget.view.value.isZoomed) return _dropPart();
    _rest = Timer(const Duration(milliseconds: 150), () => unawaited(_loadPart()));
  }

  void _dropPart() {
    _rest?.cancel();
    _request++;
    final part = _part;
    if (part == null) return;
    // The picture may still be painted in this frame.
    _part = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => part.dispose());
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null);
  }

  /// Reads what is on the screen in full resolution, if the picture there is too soft.
  Future<void> _loadPart() async {
    final (aspect, sharp, size) = (_aspect, _sharpPixels, context.size);
    if (!mounted || aspect == null || sharp == null || size == null || size.isEmpty) return;
    final view = widget.view.value;
    final geometry = ViewGeometry(width: size.width, height: size.height, aspect: aspect);
    final pixels =
        math.max(geometry.photoWidth, geometry.photoHeight) *
        geometry.fitScale(view.angle) *
        view.zoom *
        MediaQuery.devicePixelRatioOf(context);
    if (pixels <= sharp * 1.05) return;
    final seen = geometry.visiblePart(quarters: nearestQuarter(view.angle), zoom: view.zoom, x: view.x, y: view.y);
    // Some more around it, so that small movements stay sharp.
    final (marginX, marginY) = ((seen.right - seen.left) * 0.15, (seen.bottom - seen.top) * 0.15);
    final place = (
      left: math.max(0, seen.left - marginX).toDouble(),
      top: math.max(0, seen.top - marginY).toDouble(),
      right: math.min(1, seen.right + marginX).toDouble(),
      bottom: math.min(1, seen.bottom + marginY).toDouble(),
    );
    final request = ++_request;
    final id = widget.entry.id;
    final longest = View.of(context).physicalSize.longestSide.round();
    try {
      if (await widget.photos.animation(id) != null || !mounted || request != _request) return;
      final bytes = await widget.photos.imagePart(id, place, maxPixels: longest);
      if (!mounted || request != _request) return;
      if (bytes == null) {
        if (!_isWhole) {
          setState(() => _isWhole = true);
          _follow();
        }
        return;
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted || request != _request) return frame.image.dispose();
      final before = _part;
      setState(() {
        _part = frame.image;
        _partPlace = place;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => before?.dispose());
    } on Exception catch (e) {
      // The photo stays as sharp as it is.
      _log.warning('A part of a photo could not be read: $e');
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final aspect = _aspect;
      if (aspect == null) {
        // A video says it when it is played (VID-6).
        return _hasFailed && widget.entry.kind == PhotoKind.image ? const _Unreadable() : const SizedBox.expand();
      }
      final geometry = ViewGeometry(width: box.maxWidth, height: box.maxHeight, aspect: aspect);
      final (width, height) = (geometry.photoWidth, geometry.photoHeight);
      final (part, place) = (_part, _partPlace);
      return ValueListenableBuilder(
        valueListenable: widget.view,
        builder: (context, view, picture) => Center(
          child: Transform.translate(
            offset: Offset(view.x, view.y),
            child: Transform.rotate(
              angle: view.angle,
              child: Transform.scale(scale: geometry.fitScale(view.angle) * view.zoom, child: picture),
            ),
          ),
        ),
        child: ValueListenableBuilder(
          valueListenable: widget.slide,
          builder: (context, slide, picture) {
            final pose = _isAnimation ? SlidePose.rest : slide;
            return Transform.translate(
              offset: Offset(pose.x * width, pose.y * height),
              child: Transform.scale(scale: pose.zoom, child: picture),
            );
          },
          child: SizedBox(
            width: width,
            height: height,
            child: widget.wrap(
              Stack(
                fit: StackFit.expand,
                children: [
                  PhotoLayers(photos: widget.photos, id: widget.entry.id, modified: widget.entry.modified),
                  Image(
                    image: _sharp,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                  if (part != null && place != null)
                    Positioned(
                      left: place.left * width,
                      top: place.top * height,
                      width: (place.right - place.left) * width,
                      height: (place.bottom - place.top) * height,
                      child: RawImage(image: part, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Unreadable extends StatelessWidget {
  const _Unreadable();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.broken_image_outlined, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
        Text(AppLocalizations.of(context).photoUnreadable),
      ],
    ),
  );
}
