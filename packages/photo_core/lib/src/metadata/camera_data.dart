/// How the exposure was chosen.
enum ExposureMode {
  /// By the camera.
  auto,

  /// By the photographer.
  manual,

  /// Aperture by the photographer, time by the camera.
  aperturePriority,

  /// Time by the photographer, aperture by the camera.
  shutterPriority,

  /// Several photos with different exposure.
  bracket,
}

/// Which part of the picture was measured.
enum MeteringMode {
  /// The whole picture.
  average,

  /// Mostly the centre.
  centreWeighted,

  /// One spot.
  spot,

  /// Several spots.
  multiSpot,

  /// Many zones.
  pattern,

  /// A part.
  partial,
}

/// How a photo was taken. What the photo does not say is `null` (`DET-4`).
class CameraData {
  /// Creates the data.
  const CameraData({
    this.camera,
    this.lens,
    this.exposureMode,
    this.iso,
    this.compensation,
    this.aperture,
    this.shutter,
    this.focalLength,
    this.focalLength35mm,
    this.flashFired,
    this.isWhiteBalanceAuto,
    this.metering,
  });

  /// Maker and model.
  final String? camera;

  /// Lens.
  final String? lens;

  /// How the exposure was chosen.
  final ExposureMode? exposureMode;

  /// Sensitivity.
  final int? iso;

  /// Exposure compensation in EV.
  final double? compensation;

  /// Aperture as the number after `f/`.
  final double? aperture;

  /// Exposure time in seconds.
  final double? shutter;

  /// Focal length in millimetres.
  final double? focalLength;

  /// Focal length in millimetres that shows the same view on 35 mm film, as the camera wrote it.
  final int? focalLength35mm;

  /// Whether the flash fired.
  final bool? flashFired;

  /// Whether the camera chose the white balance.
  final bool? isWhiteBalanceAuto;

  /// Which part of the picture was measured.
  final MeteringMode? metering;
}

/// Maker and model in one line, without naming the maker twice.
String? cameraName(String? maker, String? model) {
  final (first, second) = (maker?.trim() ?? '', model?.trim() ?? '');
  if (second.isEmpty) return first.isEmpty ? null : first;
  if (first.isEmpty || second.toLowerCase().startsWith(first.toLowerCase())) return second;
  return '$first $second';
}
