import 'dart:typed_data';

import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/photo.dart';
import 'package:photo_core/src/photo_details.dart';
import 'package:photo_core/src/sort_order.dart';
import 'package:photo_core/src/view_geometry.dart';

/// Which photos a gallery shows.
sealed class PhotoSource {
  const PhotoSource();
}

/// The photos of the phone's camera (`CAM-1`).
final class CameraPhotos extends PhotoSource {
  /// Creates the source.
  const CameraPhotos();
}

/// The only way to read and change photos.
abstract interface class PhotoRepository {
  /// Fires after photos were added, changed or removed.
  Stream<void> get changes;

  /// Whether photos are being read into the library now.
  bool get isReading;

  /// Which photos are shown. A change fires [changes].
  abstract LibraryOptions options;

  /// The photos of [source] in [order].
  Future<PhotoList> photos(PhotoSource source, SortOrder order);

  /// The value by which [id] is sorted, or `null` if it has none.
  Future<SortValue?> sortValue(PhotoId id, SortField field);

  /// An encoded preview whose shorter side has about [size] pixels.
  ///
  /// Throws [PhotoUnavailable] if there is none.
  Future<Uint8List> preview(PhotoId id, int size);

  /// The whole photo, upright and encoded, reduced to at most [maxWidth] x [maxHeight] pixels (`VIE-3`, `VIE-4`).
  ///
  /// Throws [PhotoUnavailable] if it cannot be read or decoded.
  Future<Uint8List> screenImage(PhotoId id, {required int maxWidth, required int maxHeight});

  /// The [part] of the upright photo, encoded, in full resolution or about [maxPixels] on its longer side.
  /// `null` if the format does not allow to read a part.
  Future<Uint8List?> imagePart(PhotoId id, PhotoPart part, {required int maxPixels});

  /// The content of the file if it can be an animation, otherwise `null` (`VIE-5`).
  Future<Uint8List?> animation(PhotoId id);

  /// What the details show, `null` if the photo is not in the library.
  Future<PhotoDetails?> details(PhotoId id);

  /// How the adapters of the platform reach the photo.
  ///
  /// Throws [PhotoUnavailable] if it is not in the library.
  Future<PhotoAddress> address(PhotoId id);

  /// All folders with photos, the ones with the most photos first.
  Future<List<PhotoFolder>> folders();

  /// Reads all photos again (`LIB-19`). Completes when that is done.
  Future<void> rebuild();
}

/// The way to a photo for the platform's adapters. Other code only passes it on.
class PhotoAddress {
  /// Creates an address.
  const PhotoAddress({required this.uri, required this.mimeType});

  /// Address in the form of the platform.
  final String uri;

  /// Such as `image/jpeg`.
  final String mimeType;
}

/// Small values that survive a restart, such as the sort order.
abstract interface class SettingsStore {
  /// The value of [key], or `null` if it was never set.
  Future<String?> read(String key);

  /// Stores [value] under [key].
  Future<void> write(String key, String value);
}

/// A photo cannot be read.
class PhotoUnavailable implements Exception {
  /// Creates the exception with the [reason] for the log.
  const PhotoUnavailable(this.reason);

  /// Technical reason. Holds no path.
  final String reason;

  @override
  String toString() => 'PhotoUnavailable: $reason';
}
