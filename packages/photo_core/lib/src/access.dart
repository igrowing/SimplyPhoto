/// How much of the user's photos the app may see.
enum AccessLevel {
  /// Nothing. The library must then not conclude that photos are gone (`PRM-6`).
  none,

  /// Only photos the user selected, or only images or only videos (`PRM-5`).
  partial,

  /// All photos and videos.
  full,
}

/// What the user can be asked for next.
enum AccessRequest {
  /// The system's question for photos and videos, or for storage on older versions.
  media,

  /// The system page for all-files access, after an explanation (`PRM-1`).
  allFiles,
}

/// The permissions Android reports, and what follows from them (`requirements.md`, 2.1).
class AccessState {
  /// Creates the state of the permissions on Android version [sdk].
  const AccessState({
    required this.sdk,
    this.storage = false,
    this.images = false,
    this.videos = false,
    this.selectedOnly = false,
    this.allFiles = false,
  });

  /// API level of Android.
  final int sdk;

  /// Storage permission, up to Android 12.
  final bool storage;

  /// Access to all images, from Android 13.
  final bool images;

  /// Access to all videos, from Android 13.
  final bool videos;

  /// Access to photos the user selected, from Android 14.
  final bool selectedOnly;

  /// All-files access, from Android 11.
  final bool allFiles;

  /// What the app can see. From Android 13 all-files access alone is not enough (`PRM-2`).
  AccessLevel get level {
    if (sdk < 33) return storage || (sdk >= 30 && allFiles) ? AccessLevel.full : AccessLevel.none;
    if (images && videos) return AccessLevel.full;
    return images || videos || selectedOnly ? AccessLevel.partial : AccessLevel.none;
  }

  /// Whether the app may change files anywhere.
  bool get canChangeFiles => sdk >= 30 ? allFiles : storage;

  /// What to ask for at the first start, in this order.
  List<AccessRequest> get missing => [
    if (sdk < 30 && !storage || sdk >= 33 && level == AccessLevel.none) AccessRequest.media,
    if (sdk >= 30 && !allFiles) AccessRequest.allFiles,
  ];
}
