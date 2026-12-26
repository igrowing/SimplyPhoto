import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/histogram_view.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The details of a photo, half-transparent over it (11).
class DetailsPanel extends StatefulWidget {
  /// Creates the details of [entry].
  const DetailsPanel({required this.photos, required this.settings, required this.entry, super.key});

  /// Where the details come from.
  final PhotoRepository photos;

  /// Remembers which curves of the histogram are shown.
  final SettingsStore settings;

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

  Future<PhotoDetails?> _read() async {
    try {
      return await widget.photos.details(widget.entry.id);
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
    final ground = Theme.of(context).colorScheme.surface.withValues(alpha: 0.8);
    final safe = MediaQuery.paddingOf(context);
    final side = EdgeInsets.only(left: safe.left);
    // The histogram is more transparent than the text (DET-9), so each part brings its own ground.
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
                      color: ground,
                      child: Padding(
                        padding: side + const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (hasFailed) Padding(padding: const EdgeInsets.all(16), child: Text(texts.detailsFailed)),
                            if (details != null)
                              for (final (label, value) in detailRows(details, texts))
                                _Row(label: label, value: value, onCopy: () => unawaited(_copy(value))),
                          ],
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

/// The known values of [details] with their names, in the order shown (DET-4).
List<(String, String)> detailRows(PhotoDetails details, AppLocalizations texts) {
  final PhotoDetails(:camera, :video, :width, :height, :latitude, :longitude) = details;
  final sampleRate = video?.sampleRate;
  return [
    (texts.detailFile, details.folder.isEmpty ? details.name : '${details.folder}/${details.name}'),
    if (details.size case final size?) (texts.detailSize, formatFileSize(size)),
    if (width != null && height != null) (texts.detailDimensions, '$width × $height'),
    if (details.taken case final taken?) (texts.detailTaken, formatDayAndTime(taken)),
    if (details.modified case final modified?) (texts.detailModified, formatDayAndTime(modified)),
    if (camera.camera case final name?) (texts.detailCamera, name),
    if (camera.lens case final lens?) (texts.detailLens, lens),
    if (camera.exposureMode case final mode?)
      (
        texts.detailExposureMode,
        switch (mode) {
          ExposureMode.auto => texts.exposureAuto,
          ExposureMode.manual => texts.exposureManual,
          ExposureMode.aperturePriority => texts.exposureAperture,
          ExposureMode.shutterPriority => texts.exposureShutter,
          ExposureMode.bracket => texts.exposureBracket,
        },
      ),
    if (camera.iso case final iso?) (texts.detailIso, '$iso'),
    if (camera.compensation case final value?) (texts.detailCompensation, formatCompensation(value)),
    if (camera.aperture case final value?) (texts.detailAperture, formatAperture(value)),
    if (camera.shutter case final value?) (texts.detailShutter, formatShutter(value)),
    if (camera.focalLength case final value?) (texts.detailFocalLength, formatFocalLength(value)),
    if (camera.flashFired case final fired?) (texts.detailFlash, fired ? texts.flashFired : texts.flashNotFired),
    if (camera.isWhiteBalanceAuto case final isAuto?)
      (texts.detailWhiteBalance, isAuto ? texts.whiteBalanceAuto : texts.whiteBalanceManual),
    if (camera.metering case final metering?)
      (
        texts.detailMetering,
        switch (metering) {
          MeteringMode.average => texts.meteringAverage,
          MeteringMode.centreWeighted => texts.meteringCentre,
          MeteringMode.spot => texts.meteringSpot,
          MeteringMode.multiSpot => texts.meteringMultiSpot,
          MeteringMode.pattern => texts.meteringPattern,
          MeteringMode.partial => texts.meteringPartial,
        },
      ),
    if (video?.duration case final duration?) (texts.detailDuration, formatDuration(duration)),
    if (video?.bitrate case final bitrate?) (texts.detailBitrate, formatBitrate(bitrate)),
    if (video?.frameRate case final rate?) (texts.detailFrameRate, formatFrameRate(rate)),
    if (video?.container case final container?) (texts.detailContainer, container),
    if (video?.video case final codec?) (texts.detailVideo, codec),
    if (video?.audio case final codec?)
      (
        texts.detailAudio,
        sampleRate == null
            ? codec
            : texts.sampleRate(codec, sampleRate % 1000 == 0 ? '${sampleRate ~/ 1000}' : '${sampleRate / 1000}'),
      ),
    if (latitude != null && longitude != null) (texts.detailPosition, formatPosition(latitude, longitude)),
  ];
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, required this.onCopy});

  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onLongPress: onCopy,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 2,
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 12),
            // Paths, numbers and positions stay readable inside right-to-left text (NFR-16).
            Expanded(
              flex: 3,
              child: Text(value, textDirection: TextDirection.ltr, textAlign: TextAlign.start),
            ),
          ],
        ),
      ),
    );
  }
}
