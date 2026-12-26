import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

enum _Curve {
  red(Color(0xFFFF5252)),
  green(Color(0xFF69F0AE)),
  blue(Color(0xFF64B5FF)),
  brightness(Colors.white);

  const _Curve(this.color);

  final Color color;

  Uint32List of(Histogram histogram) => switch (this) {
    red => histogram.red,
    green => histogram.green,
    blue => histogram.blue,
    brightness => histogram.brightness,
  };

  String title(AppLocalizations texts) => switch (this) {
    red => texts.red,
    green => texts.green,
    blue => texts.blue,
    brightness => texts.brightness,
  };
}

/// The histogram of a photo with a box for each curve (DET-9, DET-10).
class HistogramView extends StatefulWidget {
  /// Creates the histogram of [entry].
  const HistogramView({required this.photos, required this.settings, required this.entry, super.key});

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// Remembers which curves are shown.
  final SettingsStore settings;

  /// The photo.
  final PhotoEntry entry;

  @override
  State<HistogramView> createState() => _HistogramViewState();
}

class _HistogramViewState extends State<HistogramView> {
  static final _log = Logger('HistogramView');
  static const _hiddenKey = 'viewer.histogram.hidden';
  static const _previewSize = 320;

  Set<_Curve> _hidden = const {};
  late Future<Histogram> _histogram = _compute();

  @override
  void initState() {
    super.initState();
    unawaited(_readHidden());
  }

  Future<void> _readHidden() async {
    final names = (await widget.settings.read(_hiddenKey))?.split(' ') ?? const <String>[];
    if (mounted) setState(() => _hidden = _Curve.values.where((curve) => names.contains(curve.name)).toSet());
  }

  @override
  void didUpdateWidget(HistogramView old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id || old.entry.modified != widget.entry.modified) _histogram = _compute();
  }

  Future<Histogram> _compute() async {
    try {
      final codec = await ui.instantiateImageCodec(await widget.photos.preview(widget.entry.id, _previewSize));
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData();
      image.dispose();
      codec.dispose();
      if (data == null) throw const PhotoUnavailable('no pixels');
      final pixels = TransferableTypedData.fromList([data]);
      return await Isolate.run(() => Histogram.of(pixels.materialize().asUint8List()));
    } on Exception catch (e, s) {
      _log.warning('A histogram could not be computed', e, s);
      rethrow;
    }
  }

  Future<void> _show(_Curve curve, {required bool isShown}) async {
    setState(() => _hidden = isShown ? ({..._hidden}..remove(curve)) : {..._hidden, curve});
    await widget.settings.write(_hiddenKey, _hidden.map((curve) => curve.name).join(' '));
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(texts.histogram, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          FutureBuilder(
            future: _histogram,
            builder: (context, snapshot) => snapshot.hasError
                ? Text(texts.histogramFailed)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: CustomPaint(
                      size: const Size(double.infinity, 120),
                      // Always on a dark ground, so that the colours are clear in both themes.
                      painter: _HistogramPainter(
                        histogram: snapshot.data,
                        curves: _Curve.values.where((curve) => !_hidden.contains(curve)).toList(),
                      ),
                    ),
                  ),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final curve in _Curve.values)
                FilterChip(
                  label: Text(curve.title(texts)),
                  selected: !_hidden.contains(curve),
                  onSelected: (isShown) => unawaited(_show(curve, isShown: isShown)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HistogramPainter extends CustomPainter {
  _HistogramPainter({required this.histogram, required this.curves});

  final Histogram? histogram;
  final List<_Curve> curves;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF202124));
    final histogram = this.histogram;
    if (histogram == null || histogram.peak == 0) return;
    for (final curve in curves) {
      final counts = curve.of(histogram);
      final line = Path();
      for (var i = 0; i < counts.length; i++) {
        final x = size.width * i / (counts.length - 1);
        // The square root keeps small counts visible beside large ones.
        final y = size.height * (1 - 0.95 * math.sqrt(math.min(1, counts[i] / histogram.peak)));
        i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
      }
      final area = Path.from(line)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas
        ..drawPath(area, Paint()..color = curve.color.withValues(alpha: 0.18))
        ..drawPath(
          line,
          Paint()
            ..color = curve.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
    }
  }

  @override
  bool shouldRepaint(_HistogramPainter old) =>
      old.histogram != histogram || old.curves.length != curves.length || !old.curves.every(curves.contains);
}
