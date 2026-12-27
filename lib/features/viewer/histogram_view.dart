import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/details_style.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

enum _Curve {
  red(light: Color(0xFFC62828), dark: Color(0xFFFF5252)),
  green(light: Color(0xFF1B7A2F), dark: Color(0xFF69F0AE)),
  blue(light: Color(0xFF1558C0), dark: Color(0xFF64B5FF)),
  brightness(light: Colors.black, dark: Colors.white);

  const _Curve({required this.light, required this.dark});

  /// Colour in the light theme.
  final Color light;

  /// Colour in the dark theme.
  final Color dark;

  Color colorIn(Brightness theme) => theme == Brightness.light ? light : dark;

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

/// The histogram of a photo with a small box for each curve, both almost transparent over it (DET-9, DET-10).
class HistogramView extends StatefulWidget {
  /// Creates the histogram of [entry].
  const HistogramView({
    required this.photos,
    required this.settings,
    required this.entry,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// Remembers which curves are shown.
  final SettingsStore settings;

  /// The photo.
  final PhotoEntry entry;

  /// Room for a camera cut-out.
  final EdgeInsets padding;

  @override
  State<HistogramView> createState() => _HistogramViewState();
}

class _HistogramViewState extends State<HistogramView> {
  static final _log = Logger('HistogramView');
  static const _hiddenKey = 'viewer.histogram.hidden';
  static const _previewSize = 320;

  /// 80 % transparent (DET-9).
  static const _curvesOpacity = 0.2;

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
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    // Together with the ground of the curves as dark or light as the table above.
    final textGround = surface.withValues(alpha: 1 - (1 - detailsOpacity) / (1 - _curvesOpacity));
    final style = detailsTextStyle(context, theme.textTheme.labelMedium);
    return ColoredBox(
      key: const ValueKey('histogram-ground'),
      color: surface.withValues(alpha: _curvesOpacity),
      child: Padding(
        padding: widget.padding,
        child: FutureBuilder(
          future: _histogram,
          builder: (context, snapshot) => snapshot.hasError
              ? ColoredBox(
                  color: textGround,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(texts.histogramFailed, style: style),
                  ),
                )
              : Semantics(
                  label: texts.histogram,
                  container: true,
                  explicitChildNodes: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        color: textGround,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Wrap(
                          children: [
                            for (final curve in _Curve.values)
                              _CurveBox(
                                title: curve.title(texts),
                                style: style,
                                color: curve.colorIn(theme.brightness),
                                rim: surface,
                                isShown: !_hidden.contains(curve),
                                onChanged: (isShown) => unawaited(_show(curve, isShown: isShown)),
                              ),
                          ],
                        ),
                      ),
                      CustomPaint(
                        size: const Size(double.infinity, 120),
                        painter: _HistogramPainter(
                          histogram: snapshot.data,
                          curves: _Curve.values.where((curve) => !_hidden.contains(curve)).toList(),
                          theme: theme.brightness,
                          rim: surface,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// A small check box in the colour of its curve. Its touch area is larger than it looks (NFR-21).
class _CurveBox extends StatelessWidget {
  const _CurveBox({
    required this.title,
    required this.style,
    required this.color,
    required this.rim,
    required this.isShown,
    required this.onChanged,
  });

  final String title;
  final TextStyle? style;
  final Color color;
  final Color rim;
  final bool isShown;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      onTap: () => onChanged(!isShown),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 24,
                  child: Transform.scale(
                    scale: 0.8,
                    child: Checkbox(
                      value: isShown,
                      onChanged: (_) => onChanged(!isShown),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      checkColor: rim,
                      fillColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected) ? color : rim.withValues(alpha: 0.6),
                      ),
                      side: BorderSide(color: color, width: 2),
                    ),
                  ),
                ),
                Text(title, style: style),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _HistogramPainter extends CustomPainter {
  _HistogramPainter({required this.histogram, required this.curves, required this.theme, required this.rim});

  final Histogram? histogram;
  final List<_Curve> curves;
  final Brightness theme;

  /// Colour around the lines, so that they stand out from any photo.
  final Color rim;

  @override
  void paint(Canvas canvas, Size size) {
    final histogram = this.histogram;
    if (histogram == null) return;
    final peak = histogram.peakOf([for (final curve in curves) curve.of(histogram)]);
    if (peak == 0) return;
    for (final curve in curves) {
      final counts = curve.of(histogram);
      final color = curve.colorIn(theme);
      final line = Path();
      for (var i = 0; i < counts.length; i++) {
        final x = size.width * i / (counts.length - 1);
        // The square root keeps small counts visible beside large ones.
        final y = size.height * (1 - 0.95 * math.sqrt(math.min(1, counts[i] / peak)));
        i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
      }
      final area = Path.from(line)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      final stroke = Paint()..style = PaintingStyle.stroke;
      canvas
        ..drawPath(area, Paint()..color = color.withValues(alpha: 0.12))
        ..drawPath(
          line,
          stroke
            ..color = rim.withValues(alpha: 0.7)
            ..strokeWidth = 4,
        )
        ..drawPath(
          line,
          stroke
            ..color = color
            ..strokeWidth = 1.8,
        );
    }
  }

  @override
  bool shouldRepaint(_HistogramPainter old) =>
      old.histogram != histogram ||
      old.theme != theme ||
      old.rim != rim ||
      old.curves.length != curves.length ||
      !old.curves.every(curves.contains);
}
