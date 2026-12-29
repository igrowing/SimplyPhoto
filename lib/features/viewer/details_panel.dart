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
    required this.onClose,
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

  /// Closes the details. The photo stays open.
  final VoidCallback onClose;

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
      unawaited(widget.addresses.lookUp(entry.id, latitude, longitude));
    });
  }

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
    // In landscape the panel lies at the start of the line (NFR-16).
    final isLeft = Directionality.of(context) == TextDirection.ltr;
    final side = EdgeInsets.only(left: isLeft ? safe.left : 0, right: isLeft ? 0 : safe.right);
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
                            ? Row(
                                children: [
                                  _CloseArrow(onTap: widget.onClose),
                                  Expanded(child: Text(texts.detailsFailed, style: detailsTableStyle(context))),
                                ],
                              )
                            : _Table(
                                onClose: widget.onClose,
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
  const DetailCell(this.name, this.value, {this.columns}) : isNamed = false;

  /// A value that needs its [name] beside it.
  const DetailCell.named(this.name, this.value, {this.columns}) : isNamed = true;

  /// What the value is.
  final String name;

  /// The value.
  final String value;

  /// Whether the name is shown.
  final bool isNamed;

  /// How many columns it takes if its row is complete. `null` lets the text decide.
  final int? columns;
}

/// Values that stand together. The cells of a packed row may need several lines, but as few as possible. If all cells
/// name their columns, they stand in one row.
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
        if (camera.camera case final name?) DetailCell(texts.detailCamera, name, columns: 2),
        if (details.size case final size?) DetailCell(texts.detailSize, formatFileSize(size), columns: 1),
        if (width != null && height != null) DetailCell(texts.detailDimensions, '$width × $height', columns: 1),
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
      isPacked: false,
      cells: [
        if (camera.flashFired case final fired?)
          DetailCell.named(texts.detailFlash, fired ? texts.flashFired : texts.flashNotFired, columns: 2),
        if (camera.focalLength case final value?)
          DetailCell(
            texts.detailFocalLength,
            formatFocalLength(value, equivalent35mm: camera.focalLength35mm),
            columns: 2,
          ),
      ],
    ),
    (
      isPacked: false,
      cells: [
        if (camera.exposureMode case final mode?)
          DetailCell.named(texts.detailExposureMode, switch (mode) {
            ExposureMode.auto => texts.exposureAuto,
            ExposureMode.manual => texts.exposureManual,
            ExposureMode.aperturePriority => texts.exposureAperture,
            ExposureMode.shutterPriority => texts.exposureShutter,
            ExposureMode.bracket => texts.exposureBracket,
          }, columns: 2),
        if (camera.compensation case final value?)
          DetailCell(texts.detailCompensation, formatCompensation(value), columns: 1),
        if (camera.shutter case final value?) DetailCell(texts.detailShutter, formatShutter(value), columns: 1),
      ],
    ),
    (
      isPacked: false,
      cells: [
        if (camera.isWhiteBalanceAuto case final isAuto?)
          DetailCell.named(
            texts.detailWhiteBalance,
            isAuto ? texts.whiteBalanceAuto : texts.whiteBalanceManual,
            columns: 2,
          ),
        if (camera.iso case final iso?) DetailCell.named(texts.detailIso, '$iso', columns: 1),
        if (camera.aperture case final value?) DetailCell(texts.detailAperture, formatAperture(value), columns: 1),
      ],
    ),
    (isPacked: false, cells: [if (camera.lens case final lens?) DetailCell(texts.detailLens, lens)]),
    (
      isPacked: false,
      cells: [
        if (camera.metering case final metering?)
          DetailCell.named(texts.detailMetering, switch (metering) {
            MeteringMode.average => texts.meteringAverage,
            MeteringMode.centreWeighted => texts.meteringCentre,
            MeteringMode.spot => texts.meteringSpot,
            MeteringMode.multiSpot => texts.meteringMultiSpot,
            MeteringMode.pattern => texts.meteringPattern,
            MeteringMode.partial => texts.meteringPartial,
          }),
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
          DetailCell(texts.detailPosition, formatPosition(latitude, longitude), columns: 1),
        // The most precise part first (AUT-19).
        if ([?details.address, ...?details.place?.parts] case final parts when showsPlace && parts.isNotEmpty)
          DetailCell(texts.detailPlace, parts.join(', '), columns: 3),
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

/// The small arrow before path and name that closes the details (DET-13).
class _CloseArrow extends StatelessWidget {
  const _CloseArrow({required this.onTap});

  /// Wide enough for a finger. The lines of the table are low.
  static const double width = 48;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    // A place of its own for screen readers, not that of the whole table (NFR-18).
    container: true,
    button: true,
    child: Tooltip(
      message: AppLocalizations.of(context).closeDetails,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: width, maxWidth: width, minHeight: 32),
          child: Icon(Icons.arrow_back, size: 20, color: Theme.of(context).colorScheme.onSurface),
        ),
      ),
    ),
  );
}

/// The details as a compact table (DET-11), with an arrow in its first line that closes them.
class _Table extends StatelessWidget {
  const _Table({required this.rows, required this.onCopy, required this.onClose});

  static const _cellPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 1);

  final List<DetailRow> rows;
  final ValueChanged<String> onCopy;
  final VoidCallback onClose;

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
      final style = detailsTableStyle(context);
      final line = BorderSide(color: theme.colorScheme.onSurface.withValues(alpha: 0.35), width: 0.5);
      final lines = <Widget>[
        if (rows.isEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _CloseArrow(onTap: onClose),
          ),
      ];
      for (final (place, (:isPacked, :cells)) in rows.indexed) {
        final width = constraints.maxWidth - (place == 0 ? _CloseArrow.width : 0);
        final column = width / tableColumns;
        final spans = [for (final cell in cells) _span(cell, style, direction)];
        final natural = [for (final span in spans) _widthOf(span, direction, scaler)];
        final columns = [for (final cell in cells) ?cell.columns];
        final arranged = columns.length == cells.length
            ? [fixedCells(columns)]
            : arrangeCells(natural, width, isPacked: isPacked);
        for (final row in arranged) {
          final hasArrow = lines.isEmpty;
          lines.add(
            DecoratedBox(
              decoration: BoxDecoration(border: Border(bottom: line)),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (hasArrow) _CloseArrow(onTap: onClose),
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
                              child: Padding(
                                padding: _cellPadding,
                                child: hasArrow
                                    ? Align(alignment: AlignmentDirectional.centerStart, child: Text.rich(spans[index]))
                                    : Text.rich(spans[index]),
                              ),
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
