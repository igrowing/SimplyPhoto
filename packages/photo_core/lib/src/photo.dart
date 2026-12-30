import 'dart:typed_data';

/// Identifies a photo. Opaque: not a path and not the id of the system media index.
extension type const PhotoId(int value) {
  /// Whether the photo is not in the library, but was only opened by another app (`VIE-23`).
  bool get isForeign => value < 0;
}

/// Kind of a photo in the wider sense of `requirements.md`, 0.
enum PhotoKind {
  /// A still image or an animated GIF.
  image,

  /// A video.
  video,
}

/// What a gallery needs to know about one photo.
class PhotoEntry {
  /// Creates an entry.
  const PhotoEntry({
    required this.id,
    required this.kind,
    required this.modified,
    required this.duration,
    this.isMotion = false,
  });

  /// Identity of the photo.
  final PhotoId id;

  /// Image or video.
  final PhotoKind kind;

  /// Modification time of the file in seconds since 1970, UTC, 0 while unknown. A preview is valid as long as it is the same.
  final int modified;

  /// Length of a video, `null` if unknown or an image.
  final Duration? duration;

  /// Whether a clip is inside the photo (`VIE-31`).
  final bool isMotion;
}

/// The photos of a gallery in the order shown. Compact, as it may hold tens of thousands.
class PhotoList {
  /// Creates a list from columns of equal length. A duration of 0 means unknown. Without [motions] no photo has a clip.
  PhotoList({
    required this.ids,
    required this.kinds,
    required this.modified,
    required this.durations,
    Uint8List? motions,
  }) : motions = motions ?? Uint8List(ids.length) {
    if ([kinds, modified, durations, this.motions].any((column) => column.length != ids.length)) {
      throw ArgumentError('The columns must have the same length');
    }
  }

  /// A list without photos.
  PhotoList.empty() : this(ids: Int64List(0), kinds: Uint8List(0), modified: Int64List(0), durations: Int64List(0));

  /// Values of [PhotoId].
  final Int64List ids;

  /// Indexes of [PhotoKind].
  final Uint8List kinds;

  /// Seconds since 1970.
  final Int64List modified;

  /// Milliseconds.
  final Int64List durations;

  /// 1 for photos with a clip inside.
  final Uint8List motions;

  /// This list with [entry] at [at], or at the end if it is shorter.
  PhotoList withEntry(PhotoEntry entry, {required int at}) {
    final place = at.clamp(0, length);
    List<int> column(List<int> values, int value) => [...values.take(place), value, ...values.skip(place)];
    return PhotoList(
      ids: Int64List.fromList(column(ids, entry.id.value)),
      kinds: Uint8List.fromList(column(kinds, entry.kind.index)),
      modified: Int64List.fromList(column(modified, entry.modified)),
      durations: Int64List.fromList(column(durations, entry.duration?.inMilliseconds ?? 0)),
      motions: Uint8List.fromList(column(motions, entry.isMotion ? 1 : 0)),
    );
  }

  /// Number of photos.
  int get length => ids.length;

  /// Whether there are no photos.
  bool get isEmpty => ids.isEmpty;

  /// The photo at [index].
  PhotoEntry operator [](int index) => PhotoEntry(
    id: PhotoId(ids[index]),
    kind: PhotoKind.values[kinds[index]],
    modified: modified[index],
    duration: durations[index] == 0 ? null : Duration(milliseconds: durations[index]),
    isMotion: motions[index] == 1,
  );
}
