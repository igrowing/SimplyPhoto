import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/details_style.dart';
import 'package:simplyphoto/features/viewer/histogram_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// The details of a photo, half-transparent over it (11).
class DetailsPanel extends StatefulWidget {
  /// Creates the details of [entry].
  const DetailsPanel({
    required this.photos,
    required this.settings,
    required this.addresses,
    required this.entry,
    super.key,
  });

  /// Where the details come from.
  final PhotoRepository photos;

  /// Remembers which curves of the histogram are shown.
  final SettingsStore settings;

  /// Looks up street and number.
  final AddressLookup addresses;

  /// The photo.
  final PhotoEntry entry;

  @override
  State<DetailsPanel> createState() => _DetailsPanelState();
}

class _DetailsPanelState extends State<DetailsPanel> {
  static final _log = Logger('DetailsPanel');

  late Future<PhotoDetails?> _details = _read();

  @override
  void didUpdateWidget(DetailsPanel old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id || old.entry.modified != widget.entry.modified) _details = _read();
  }

  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    // Another tag or title is to be seen at once.
    _changes = widget.photos.changes.listen((_) => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _addressTimer?.cancel();
    unawaited(_changes.cancel());
    super.dispose();
  }

  /// Keeps the old values on the screen until the new ones are there.
  Future<void> _refresh() async {
    final entry = widget.entry;
    try {
      final details = await widget.photos.details(entry.id);
      if (!mounted || widget.entry.id != entry.id) return;
      setState(() {
        _details = SynchronousFuture(details);
      });
    } on Exception catch (e, s) {
      _log.severe('The details of a photo could not be read again', e, s);
    }
  }

  /// Photos the user only passes by are not looked up.
  static const _glance = Duration(milliseconds: 500);
  Timer? _addressTimer;

  void _lookUp(PhotoEntry entry, PhotoDetails details) {
    final PhotoDetails(:latitude, :longitude, :address) = details;
    if (latitude == null || longitude == null || address != null) return;
    _addressTimer = Timer(_glance, () {
      // The address would not be shown (DET-6).
      if (PinnedScope.read(context)?.value ?? false) return;
      unawaited(widget.addresses.lookUp(entry.id, latitude, longitude, ask: _askForAddresses));
    });
  }

  /// Explains what is sent to whom (AUT-22).
  Future<bool?> _askForAddresses() => showDialog<bool>(
    context: context,
    builder: (context) {
      final texts = AppLocalizations.of(context);
      return AlertDialog(
        title: Text(texts.askAddresses),
        content: SingleChildScrollView(child: Text(texts.askAddressesText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.answerNo)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.allow)),
        ],
      );
    },
  );

  Future<PhotoDetails?> _read() async {
    final entry = widget.entry;
    _addressTimer?.cancel();
    try {
      final details = await widget.photos.details(entry.id);
      if (details != null && mounted && widget.entry.id == entry.id) _lookUp(entry, details);
      return details;
    } on Exception catch (e, s) {
      _log.severe('The details of a photo could not be read', e, s);
      rethrow;
    }
  }

  Future<void> _copy(String value) async {
    final messenger = ScaffoldMessenger.of(context);
    final text = AppLocalizations.of(context).copied;
    await Clipboard.setData(ClipboardData(text: value));
    messenger.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final ground = Theme.of(context).colorScheme.surface.withValues(alpha: detailsOpacity);
    final safe = MediaQuery.paddingOf(context);
    final side = EdgeInsets.only(left: safe.left);
    // The curves of the histogram bring a more transparent ground of their own (DET-9).
    return Material(
      type: MaterialType.transparency,
      child: FutureBuilder(
        future: _details,
        builder: (context, snapshot) {
          final texts = AppLocalizations.of(context);
          final details = snapshot.data;
          final hasFailed = details == null && snapshot.connectionState == ConnectionState.done;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Keeps scrolled text out of the status bar.
              ColoredBox(
                color: ground,
                child: SizedBox(height: safe.top),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    ColoredBox(
                      key: const ValueKey('details-ground'),
                      color: ground,
                      child: Padding(
                        padding: side + const EdgeInsets.all(6),
                        child: hasFailed
                            ? Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  texts.detailsFailed,
                                  style: detailsTextStyle(context, Theme.of(context).textTheme.bodySmall),
                                ),
                              )
                            : _Table(
                                rows: details == null
                                    ? const []
                                    : detailRows(details, texts, showsPlace: !PinnedScope.of(context)),
                                onCopy: (value) => unawaited(_copy(value)),
                              ),
                      ),
                    ),
                    if (widget.entry.kind == PhotoKind.image)
                      HistogramView(
                        photos: widget.photos,
                        settings: widget.settings,
                        entry: widget.entry,
                        padding: side,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One value of the details.
@immutable
class DetailCell {
  /// A value whose meaning is plain to see. [name] is for screen readers only.
  const DetailCell(this.name, this.value) : isNamed = false, staysWithNext = false;

  /// A value that needs its [name] beside it.
  const DetailCell.named(this.name, this.value, {this.staysWithNext = false}) : isNamed = true;

  /// What the value is.
  final String name;

  /// The value.
  final String value;

  /// Whether the name is shown.
  final bool isNamed;

  /// Whether the next cell always stands in the same row.
  final bool staysWithNext;
}

/// Values that stand together. The cells of a packed row may need several lines, but as few as possible.
typedef DetailRow = ({bool isPacked, List<DetailCell> cells});

/// The known values of [details] in the rows of the table in `requirements.md`, 11 (DET-4, DET-11). Position and
/// place only if it [showsPlace] (DET-6).
List<DetailRow> detailRows(PhotoDetails details, AppLocalizations texts, {required bool showsPlace}) {
  final PhotoDetails(:camera, :video, :width, :height, :latitude, :longitude) = details;
  final sampleRate = video?.sampleRate;
  final tags = [
    for (final tag in details.tags)
      if (!isSameTag(tag, favoriteTag)) tag,
  ];
  final favourite = DetailCell.named(texts.detailFavourite, hasFavorite(details.tags) ? texts.yes : texts.no);
  final rows = <DetailRow>[
    (
      isPacked: false,
      cells: [
        DetailCell(texts.detailFile, details.folder.isEmpty ? details.name : '${details.folder}/${details.name}'),
      ],
    ),
    (
      isPacked: false,
      cells: [
        if (details.size case final size?) DetailCell(texts.detailSize, formatFileSize(size)),
        if (width != null && height != null) DetailCell(texts.detailDimensions, '$width × $height'),
      ],
    ),
    (
      isPacked: false,
      cells: [
        if (details.taken case final taken?) DetailCell.named(texts.detailTaken, formatDayAndTime(taken)),
        if (details.modified case final modified?) DetailCell.named(texts.detailModified, formatDayAndTime(modified)),
      ],
    ),
    (
      isPacked: true,
      cells: [
        if (camera.camera case final name?) DetailCell(texts.detailCamera, name),
        if (camera.lens case final lens?) DetailCell(texts.detailLens, lens),
        if (camera.exposureMode case final mode?)
          DetailCell.named(texts.detailExposureMode, switch (mode) {
            ExposureMode.auto => texts.exposureAuto,
            ExposureMode.manual => texts.exposureManual,
            ExposureMode.aperturePriority => texts.exposureAperture,
            ExposureMode.shutterPriority => texts.exposureShutter,
            ExposureMode.bracket => texts.exposureBracket,
          }),
        if (camera.iso case final iso?) DetailCell.named(texts.detailIso, '$iso'),
        if (camera.compensation case final value?) DetailCell(texts.detailCompensation, formatCompensation(value)),
        if (camera.aperture case final value?) DetailCell(texts.detailAperture, formatAperture(value)),
        if (camera.shutter case final value?) DetailCell(texts.detailShutter, formatShutter(value)),
        if (camera.focalLength case final value?) DetailCell(texts.detailFocalLength, formatFocalLength(value)),
        if (camera.flashFired case final fired?)
          DetailCell.named(texts.detailFlash, fired ? texts.flashFired : texts.flashNotFired),
        if (camera.isWhiteBalanceAuto case final isAuto?)
          DetailCell.named(texts.detailWhiteBalance, isAuto ? texts.whiteBalanceAuto : texts.whiteBalanceManual),
        if (camera.metering case final metering?)
          DetailCell.named(texts.detailMetering, switch (metering) {
            MeteringMode.average => texts.meteringAverage,
            MeteringMode.centreWeighted => texts.meteringCentre,
            MeteringMode.spot => texts.meteringSpot,
            MeteringMode.multiSpot => texts.meteringMultiSpot,
            MeteringMode.pattern => texts.meteringPattern,
            MeteringMode.partial => texts.meteringPartial,
          }, staysWithNext: video == null),
        if (video == null) favourite,
      ],
    ),
    (
      isPacked: true,
      cells: [
        if (video?.duration case final duration?) DetailCell(texts.detailDuration, formatDuration(duration)),
        if (video?.bitrate case final bitrate?) DetailCell(texts.detailBitrate, formatBitrate(bitrate)),
        if (video?.frameRate case final rate?) DetailCell(texts.detailFrameRate, formatFrameRate(rate)),
        if (video?.container case final container?) DetailCell(texts.detailContainer, container),
        if (video?.video case final codec?) DetailCell.named(texts.detailVideo, codec),
        if (video?.audio case final codec?)
          DetailCell.named(
            texts.detailAudio,
            sampleRate == null
                ? codec
                : texts.sampleRate(codec, sampleRate % 1000 == 0 ? '${sampleRate ~/ 1000}' : '${sampleRate / 1000}'),
          ),
        if (video != null) favourite,
      ],
    ),
    (
      isPacked: false,
      cells: [
        if (showsPlace && latitude != null && longitude != null)
          DetailCell(texts.detailPosition, formatPosition(latitude, longitude)),
        // The most precise part first (AUT-19).
        if ([?details.address, ...?details.place?.parts] case final parts when showsPlace && parts.isNotEmpty)
          DetailCell(texts.detailPlace, parts.join(', ')),
      ],
    ),
    (isPacked: false, cells: [if (tags.isNotEmpty) DetailCell.named(texts.fieldTags, tags.join(', '))]),
    // Not beside the tags, which have a full row.
    (
      isPacked: false,
      cells: [if (details.labels.isNotEmpty) DetailCell.named(texts.detailLabels, details.labels.join(', '))],
    ),
  ];
  return [
    for (final row in rows)
      if (row.cells.isNotEmpty) row,
  ];
}

/// The details as a compact table (DET-11).
class _Table extends StatelessWidget {
  const _Table({required this.rows, required this.onCopy});

  static const _cellPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 4);

  final List<DetailRow> rows;
  final ValueChanged<String> onCopy;

  InlineSpan _span(DetailCell cell, TextStyle style, TextDirection direction) {
    // Paths, numbers and positions stay readable inside right-to-left text (NFR-16).
    final value = direction == TextDirection.rtl ? '\u2066${breakable(cell.value)}\u2069' : breakable(cell.value);
    return TextSpan(
      style: style,
      children: [
        if (cell.isNamed) TextSpan(text: '${cell.name} '),
        TextSpan(
          text: value,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  double _widthOf(InlineSpan span, TextDirection direction, TextScaler scaler) {
    final painter = TextPainter(text: span, textDirection: direction, textScaler: scaler)..layout();
    final width = painter.width;
    painter.dispose();
    // One more, so that rounding does not break the line.
    return width.ceilToDouble() + _cellPadding.horizontal + 1;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final direction = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      final theme = Theme.of(context);
      final style = detailsTextStyle(context, theme.textTheme.bodySmall);
      final line = BorderSide(color: theme.colorScheme.onSurface.withValues(alpha: 0.35), width: 0.5);
      final column = constraints.maxWidth / tableColumns;
      final lines = <Widget>[];
      for (final (:isPacked, :cells) in rows) {
        final spans = [for (final cell in cells) _span(cell, style, direction)];
        final natural = [for (final span in spans) _widthOf(span, direction, scaler)];
        final pair = cells.indexWhere((cell) => cell.staysWithNext);
        final arranged = arrangeCells(natural, constraints.maxWidth, isPacked: isPacked, pair: pair < 0 ? null : pair);
        for (final row in arranged) {
          lines.add(
            DecoratedBox(
              decoration: BoxDecoration(border: Border(bottom: line)),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (place, (:index, :span)) in row.indexed)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          border: BorderDirectional(start: place == 0 ? BorderSide.none : line),
                        ),
                        child: SizedBox(
                          width: column * span,
                          child: Semantics(
                            label: '${cells[index].name}: ${cells[index].value}',
                            excludeSemantics: true,
                            onLongPress: () => onCopy(cells[index].value),
                            child: InkWell(
                              onLongPress: () => onCopy(cells[index].value),
                              child: Padding(padding: _cellPadding, child: Text.rich(spans[index])),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lines);
    },
  );
}
