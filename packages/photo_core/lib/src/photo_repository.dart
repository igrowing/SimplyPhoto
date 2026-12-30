import 'dart:typed_data';

import 'package:photo_core/src/albums.dart';
import 'package:photo_core/src/faces/people.dart';
import 'package:photo_core/src/folder_rules.dart';
import 'package:photo_core/src/labels/tagging_rules.dart';
import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/map/map_camera.dart';
import 'package:photo_core/src/metadata/metadata_change.dart';
import 'package:photo_core/src/metadata/motion_clip.dart';
import 'package:photo_core/src/photo.dart';
import 'package:photo_core/src/photo_details.dart';
import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/requests/app_request.dart';
import 'package:photo_core/src/search_words.dart';
import 'package:photo_core/src/sort_order.dart';
import 'package:photo_core/src/view_geometry.dart';

/// Which photos a gallery shows.
sealed class PhotoSource {
  const PhotoSource();

  /// Whether these are the deleted photos, which can only be restored or deleted for good (`ALB-8`).
  bool get isRecycleBin => switch (this) {
    AlbumPhotos(album: FixedAlbumId(album: FixedAlbum.recycleBin)) => true,
    _ => false,
  };
}

/// The photos of the phone's camera (`CAM-1`).
final class CameraPhotos extends PhotoSource {
  /// Creates the source.
  const CameraPhotos();
}

/// The photos of an album (3.4).
final class AlbumPhotos extends PhotoSource {
  /// Creates the source.
  const AlbumPhotos(this.album);

  /// Which album.
  final AlbumId album;
}

/// The photos of the whole library that fit a filter or a search.
final class FilteredPhotos extends PhotoSource {
  /// Creates the source.
  const FilteredPhotos(this.filter);

  /// Which photos.
  final PhotoFilter filter;
}

/// These photos and no others, such as those of a map pin (`MAP-10`).
final class ChosenPhotos extends PhotoSource {
  /// Creates the source from values of [PhotoId].
  const ChosenPhotos(this.ids);

  /// Creates the source from a list.
  ChosenPhotos.of(List<PhotoId> photos) : this(Int64List.fromList([for (final photo in photos) photo.value]));

  /// Which photos.
  final Int64List ids;
}

/// Photos taken within so many metres have the same address (`AUT-24`).
const addressDistance = 30.0;

/// The only way to read and change photos.
abstract interface class PhotoRepository {
  /// Fires after photos were added, changed or removed.
  Stream<void> get changes;

  /// Whether photos are being read into the library now.
  bool get isReading;

  /// Whether that is the first time, so that most photos are not known yet (`AUT-8`).
  bool get isFilling;

  /// Which photos are shown. A change fires [changes].
  abstract LibraryOptions options;

  /// The photos of [source] in [order].
  Future<PhotoList> photos(PhotoSource source, SortOrder order);

  /// Where the photos of [source] were taken. Those without a position are left out (`MAP-6`).
  Future<PhotoPositions> positions(PhotoSource source);

  /// Stores the [address] of the photo [id], and of all others taken within [addressDistance] (`AUT-24`).
  Future<void> saveAddress(PhotoId id, String address);

  /// Whether any address is stored.
  Future<bool> hasAddresses();

  /// Forgets all addresses (`AUT-24`).
  Future<void> deleteAddresses();

  /// The persons in the photos (18.5).
  PeopleLibrary get people;

  /// How many images were looked at for all that is [wanted] (`SET-2`).
  Future<LabelProgress> labelProgress(Recognition wanted);

  /// The next [limit] images that were not looked at for something [wanted], newest first (`AUT-8`). Those that failed
  /// come last. Faces are not looked for in hidden photos (`PEO-13`).
  Future<List<LabelJob>> photosToLabel(int limit, Recognition wanted);

  /// Stores what was recognized in a photo, unless its file changed meanwhile. Fires [changes] now and then.
  Future<void> saveLabels(LabelJob job, List<String> labels);

  /// Counts a failed attempt. After [labelAttempts] the photo is skipped (`AUT-15`).
  Future<void> countLabelFailure(LabelJob job);

  /// Has all photos recognized again. They keep their labels until then.
  Future<void> forgetLabels();

  /// How many photos fit [filter] (`FIL-7`).
  Future<int> countOf(PhotoFilter filter);

  /// The words that occur in the library (8.1).
  Future<List<SearchWord>> searchWords();

  /// The days on which photos were taken, or on which their files were modified, with the number of photos (`FOL-13`).
  Future<Map<DateTime, int>> days({required bool byTaken});

  /// The saved albums with what they hold now. A file that cannot be read is left out.
  Future<List<(SavedAlbum, PhotoGroup)>> savedAlbums();

  /// Whether [folder] has a saved album called [name].
  Future<bool> hasSavedAlbum(PhotoFolder folder, String name);

  /// Saves a filter as the album [name] in [folder] (`ALB-1`). One of the same name is replaced.
  ///
  /// Throws a [FolderException].
  Future<SavedAlbumId> saveAlbum(PhotoFolder folder, String name, PhotoFilter filter, SortOrder order);

  /// Gives a saved album another name. Throws a [FolderException].
  Future<SavedAlbumId> renameSavedAlbum(SavedAlbumId album, String name);

  /// Deletes the file of a saved album, no photos (`ALB-10`). Throws a [FolderException].
  Future<void> deleteSavedAlbum(SavedAlbumId album);

  /// The value by which [id] is sorted, or `null` if it has none.
  Future<SortValue?> sortValue(PhotoId id, SortField field);

  /// An encoded preview whose shorter side has about [size] pixels.
  ///
  /// Throws [PhotoUnavailable] if there is none, and `PreviewUnwanted` if [isWanted] says that nobody needs it any more
  /// when it is its turn.
  Future<Uint8List> preview(PhotoId id, int size, {bool Function()? isWanted});

  /// The whole photo, upright and encoded, reduced to at most [maxWidth] x [maxHeight] pixels (`VIE-3`, `VIE-4`).
  ///
  /// Throws [PhotoUnavailable] if it cannot be read or decoded.
  Future<Uint8List> screenImage(PhotoId id, {required int maxWidth, required int maxHeight});

  /// The [part] of the upright photo, encoded, in full resolution or about [maxPixels] on its longer side.
  /// `null` if the format does not allow to read a part.
  Future<Uint8List?> imagePart(PhotoId id, PhotoPart part, {required int maxPixels});

  /// The content of the file if it can be an animation, otherwise `null` (`VIE-5`).
  Future<Uint8List?> animation(PhotoId id);

  /// How many of [ids] are videos, also in the recycle bin.
  Future<int> countVideos(List<PhotoId> ids);

  /// Where the clip of the photo [id] lies in its file, `null` if there is none (`VIE-35`).
  ///
  /// Throws [PhotoUnavailable] if the file cannot be read.
  Future<MotionClip?> motionClip(PhotoId id);

  /// What the details show, `null` if the photo is not in the library.
  Future<PhotoDetails?> details(PhotoId id);

  /// Where the video [id] goes on, `null` for its beginning (`VID-13`).
  Future<Duration?> stoppedAt(PhotoId id);

  /// Remembers where the video [id] was stopped. `null` lets it begin anew. Does not fire [changes], as no gallery shows it.
  Future<void> saveStoppedAt(PhotoId id, Duration? position);

  /// How the adapters of the platform reach the photo.
  ///
  /// Throws [PhotoUnavailable] if it is not in the library.
  Future<PhotoAddress> address(PhotoId id);

  /// The [address] of each of [ids], in their order.
  Future<List<PhotoAddress>> addressesOf(List<PhotoId> ids);

  /// The photo in [file] if any gallery may show it, otherwise `null` (`VIE-22`).
  Future<PhotoId?> find(ForeignFile file);

  /// Makes a photo that is not in the library readable here, as long as the app runs (`VIE-23`). Its id
  /// [PhotoId.isForeign]. [photos] knows it as [ChosenPhotos].
  PhotoId openForeign(ForeignFile file, PhotoKind kind);

  /// Reads new files directly in [folder] into the library. Completes when that is done.
  Future<void> readFolder(PhotoFolder folder);

  /// Whether the photo at the [uri] of an earlier [address] is in the library and not hidden.
  Future<bool> isShown(String uri);

  /// All folders with photos, the ones with the most photos first.
  Future<List<PhotoFolder>> folders();

  /// What the folders with photos hold, for the Albums tab.
  Future<List<FolderContent>> folderContents();

  /// What the albums [FixedAlbum.favourites] and [FixedAlbum.tagged] hold.
  Future<({PhotoGroup favourites, PhotoGroup tagged})> tagContents();

  /// Which photos have tags. A photo without any is not in it.
  Future<Map<PhotoId, PhotoMarks>> marks();

  /// How many of [ids] have each tag. Without [ids], how many of all photos.
  Future<Map<String, int>> tagCounts({List<PhotoId>? ids});

  /// The photos with [tag].
  Future<List<PhotoId>> photosWithTag(String tag);

  /// How many of [ids] have a format that cannot hold metadata (`EDT-14`).
  Future<int> libraryOnlyCount(List<PhotoId> ids);

  /// For how many of [ids] the user entered something that is not in the file, as its format cannot hold it (`BAK-18`).
  /// The star alone does not count.
  Future<int> incompleteCount(List<PhotoId> ids);

  /// Finds out which of [ids] cannot be written (`EDT-11`, `OPS-15`). Changes nothing.
  ///
  /// Only files that can hold metadata are looked at, or all of them with [everyFormat].
  Future<List<PhotoFailure>> checkWritable(List<PhotoId> ids, {bool everyFormat});

  /// Copies [ids] into [folder] (19.1). A taken name gets a number. The copies have all that is known of the photos.
  Future<ChangeReport> copyPhotos(
    List<PhotoId> ids,
    PhotoFolder folder, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  });

  /// Moves [ids] into [folder] (19.1). They keep their ids and all that is known of them. A taken name gets a number.
  Future<ChangeReport> movePhotos(
    List<PhotoId> ids,
    PhotoFolder folder, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  });

  /// Gives the file of [id] another [name], without its extension (`VIE-15`). Throws a [FolderException].
  Future<void> renamePhoto(PhotoId id, String name);

  /// Moves [ids] to the recycle bin (`OPS-8`). A photo for which that fails stays where it is (`OPS-22`).
  Future<ChangeReport> deletePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  });

  /// Puts those of [ids] that are in the recycle bin back to where they were (`OPS-19`).
  Future<ChangeReport> restorePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  });

  /// Deletes those of [ids] that are in the recycle bin for good (`OPS-20`).
  Future<ChangeReport> erasePhotos(
    List<PhotoId> ids, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  });

  /// What the recycle bin holds (`ALB-7`).
  Future<PhotoGroup> binContent();

  /// When each photo in the recycle bin is deleted for good, in seconds since 1970 (`ALB-8`).
  Future<Map<PhotoId, int>> binExpiries();

  /// Deletes photos for good whose time in the recycle bin is over, at most once a day (`OPS-18`).
  Future<void> cleanRecycleBin();

  /// Whether any gallery may show [id] now: it is there, not deleted and not hidden.
  Future<bool> isListed(PhotoId id);

  /// Why nothing can be written into [folder], `null` if it can (`FOL-11`).
  Future<FailureReason?> checkFolder(PhotoFolder folder);

  /// Changes the metadata of [ids], in the photos whose format can hold it, and in the library (15.4).
  ///
  /// Calls [onProgress] with the number of photos done. Stops before the next photo when [isCancelled] says so.
  Future<ChangeReport> changeMetadata(
    List<PhotoId> ids,
    MetadataChange change, {
    void Function(int done)? onProgress,
    bool Function()? isCancelled,
  });

  /// The folders with photos that the [options] hide (`COL-13`).
  Future<List<PhotoFolder>> hiddenFolders();

  /// Where [folder] is on the device, as text for the user (13.2). Throws a [FolderException].
  Future<String> pathOf(PhotoFolder folder);

  /// Whether [folder] exists now.
  Future<bool> folderExists(PhotoFolder folder);

  /// Creates a folder for photos where new albums belong (`COL-22`).
  ///
  /// Throws a [FolderException].
  Future<PhotoFolder> createFolder(String name);

  /// Gives [folder] another name or path (13.2). Its photos keep everything known about them (`LIB-17`).
  ///
  /// Throws a [FolderException]. The folder then has its old name.
  Future<PhotoFolder> renameFolder(PhotoFolder folder, String text);

  /// A place for [folder] inside [parent] that nothing is at. It has a number if its name is taken there, or by one
  /// of the [planned] folders, which do not exist yet (`OPS-25`).
  /// Throws a [FolderException].
  Future<PhotoFolder> freePlaceIn(PhotoFolder parent, PhotoFolder folder, {Iterable<PhotoFolder> planned = const []});

  /// Moves [folder] with everything in it into [parent] on the same volume, and returns its new place (`OPS-25`). It
  /// stays if it is there already.
  ///
  /// Throws a [FolderException]. The folder then is where it was.
  Future<PhotoFolder> moveFolderInto(PhotoFolder parent, PhotoFolder folder);

  /// Removes [folder] if nothing is in it. Returns whether it was removed.
  Future<bool> removeEmptyFolder(PhotoFolder folder);

  /// Makes the system leave [folder] and its subfolders out of its media index, or read them again (`COL-23`).
  ///
  /// Throws a [FolderException].
  Future<void> setHiddenFromAllApps(PhotoFolder folder, {required bool isHidden});

  /// Reads all photos again (`LIB-19`). Completes when that is done.
  Future<void> rebuild();
}

/// What is looked for in photos: words that describe them (`AUT-1`), and faces (`PEO-1`).
typedef Recognition = ({bool labels, bool faces});

/// A photo to be recognized.
class LabelJob {
  /// Creates the job.
  const LabelJob({
    required this.id,
    required this.uri,
    required this.modified,
    required this.size,
    this.wanted = (labels: true, faces: false),
  });

  /// Which photo.
  final PhotoId id;

  /// Address in the form of the platform.
  final String uri;

  /// State of the file, in seconds since 1970.
  final int modified;

  /// Bytes.
  final int? size;

  /// What is still missing.
  final Recognition wanted;
}

/// How far the recognition is.
class LabelProgress {
  /// Creates the progress.
  const LabelProgress({required this.done, required this.total});

  /// Number of images that were looked at.
  final int done;

  /// Number of all images.
  final int total;

  /// Number of images that were not looked at.
  int get waiting => total - done;

  /// The progress after one more photo.
  LabelProgress withOneMore() => LabelProgress(done: done < total ? done + 1 : total, total: total);
}

/// What the star of a photo shows (`GAL-11`).
class PhotoMarks {
  /// Creates the marks.
  const PhotoMarks({required this.isFavourite, required this.hasOtherTags});

  /// Without tags.
  static const none = PhotoMarks(isFavourite: false, hasOtherTags: false);

  /// Whether it has the tag `favorite`.
  final bool isFavourite;

  /// Whether it has any other tag.
  final bool hasOtherTags;

  /// These marks for a favourite or not.
  PhotoMarks withFavourite({required bool isFavourite}) =>
      PhotoMarks(isFavourite: isFavourite, hasOtherTags: hasOtherTags);

  @override
  bool operator ==(Object other) =>
      other is PhotoMarks && other.isFavourite == isFavourite && other.hasOtherTags == hasOtherTags;

  @override
  int get hashCode => Object.hash(isFavourite, hasOtherTags);
}

/// Why a photo could not be changed.
enum FailureReason {
  /// The file is write-protected, or the system does not allow the app to write it.
  protected,

  /// The file is gone, or its storage is.
  missing,

  /// The content of the file is damaged, or holds something the app cannot keep.
  damaged,

  /// No room for the new file.
  full,

  /// Another app changed the file at the same time.
  changed,

  /// Anything else. The reason is in the log.
  other,
}

/// A photo that could not be changed (`OPS-14`).
class PhotoFailure {
  /// Creates it.
  const PhotoFailure(this.name, this.reason);

  /// Folder and name of the file.
  final String name;

  /// Why.
  final FailureReason reason;
}

/// The result of changing several photos.
class ChangeReport {
  /// Creates the report.
  const ChangeReport({required this.done, required this.total, required this.failures, this.libraryOnly = 0});

  /// Number of photos that are changed now.
  final int done;

  /// Number of photos that were to be changed.
  final int total;

  /// Photos that could not be changed.
  final List<PhotoFailure> failures;

  /// Number of changed photos whose format cannot hold the metadata (`EDT-14`).
  final int libraryOnly;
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

/// A MIME type that fits all [types], such as `image/*`.
String commonMimeType(List<String> types) {
  final all = types.toSet();
  if (all.length == 1) return all.first;
  final kinds = {for (final type in all) type.split('/').first};
  return kinds.length == 1 ? '${kinds.first}/*' : '*/*';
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
