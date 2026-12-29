import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:photo_core/src/faces/people.dart';
import 'package:photo_core/src/folder_rules.dart';
import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/messengers.dart';
import 'package:photo_core/src/photo.dart';
import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/places/fold_text.dart';

/// How many photos the picture of an album shows (`COL-3`).
const coverSize = 4;

/// Identifies an album.
sealed class AlbumId {
  const AlbumId();

  /// Text form. Equal albums have equal keys.
  String get key;

  @override
  bool operator ==(Object other) => other is AlbumId && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Albums the app offers by itself. They cannot be moved, hidden, renamed or deleted (`COL-14`).
enum FixedAlbum {
  /// Photos with the tag `favorite`.
  favourites,

  /// Photos with any other tag.
  tagged,

  /// All images.
  allPhotos,

  /// All videos.
  allVideos,

  /// All photos and videos (`COL-20`).
  everything,

  /// Deleted photos (`ALB-7`). They are in no other album.
  recycleBin,
}

/// A [FixedAlbum].
final class FixedAlbumId extends AlbumId {
  /// Creates the id.
  const FixedAlbumId(this.album);

  /// Which one.
  final FixedAlbum album;

  @override
  String get key => 'fixed:${album.name}';
}

/// All folders of a messenger (`COL-7`).
final class MessengerAlbumId extends AlbumId {
  /// Creates the id.
  const MessengerAlbumId(this.messenger);

  /// Which one.
  final Messenger messenger;

  @override
  String get key => 'messenger:${messenger.name}'.toLowerCase();
}

/// One folder (`COL-9`).
final class FolderAlbumId extends AlbumId {
  /// Creates the id.
  const FolderAlbumId(this.folder);

  /// Which one.
  final PhotoFolder folder;

  @override
  String get key => 'folder:${folder.key}';
}

/// A filter the user saved in a file (`ALB-1`).
final class SavedAlbumId extends AlbumId {
  /// Creates the id of the album in the file at [path] on [volume].
  const SavedAlbumId({required this.volume, required this.path});

  /// Name of the storage volume.
  final String volume;

  /// Path of the file on the volume.
  final String path;

  /// Name of the file without its extension.
  String get name => p.posix.basenameWithoutExtension(path);

  /// The folder of the file, and its name without extension.
  ({PhotoFolder folder, String name}) get place {
    final folder = p.posix.dirname(path);
    return (folder: PhotoFolder(volume: volume, path: folder == '.' ? '' : folder, count: 0), name: name);
  }

  @override
  String get key => 'saved:$volume:$path'.toLowerCase();
}

/// The photos of a person (18.5).
final class PersonAlbumId extends AlbumId {
  /// Creates the id.
  const PersonAlbumId(this.person);

  /// The internal number (`PEO-4`).
  final int person;

  @override
  String get key => 'person:$person';
}

/// A photo for the picture of an album.
class CoverPhoto {
  /// Creates it.
  const CoverPhoto(this.entry, this.time);

  /// The photo.
  final PhotoEntry entry;

  /// Date taken, or date of the file if that is unknown, in milliseconds.
  final int time;
}

/// What the library knows about a group of photos.
class PhotoGroup {
  /// Creates it.
  const PhotoGroup({required this.images, required this.videos, required this.bytes, required this.cover});

  /// No photos.
  static const empty = PhotoGroup(images: 0, videos: 0, bytes: 0, cover: []);

  /// Number of images.
  final int images;

  /// Number of videos.
  final int videos;

  /// Storage used.
  final int bytes;

  /// The newest images and the newest videos, up to [coverSize] of each.
  final List<CoverPhoto> cover;
}

/// The photos directly in one folder.
class FolderContent extends PhotoGroup {
  /// Creates it.
  const FolderContent({
    required this.folder,
    required super.images,
    required super.videos,
    required super.bytes,
    required super.cover,
  });

  /// The folder.
  final PhotoFolder folder;
}

/// An album as a tile shows it.
class Album {
  /// Creates an album.
  const Album({
    required this.id,
    required this.name,
    required this.count,
    required this.bytes,
    required this.newest,
    required this.cover,
    this.saved,
    this.face,
  });

  /// Identity.
  final AlbumId id;

  /// Name of a folder, messenger or person. Empty for a [FixedAlbum], whose name is a text of the app, and for a person
  /// without a name.
  final String name;

  /// Number of photos and videos.
  final int count;

  /// Storage used.
  final int bytes;

  /// Date of the newest photo in milliseconds, or when the album was created.
  final int newest;

  /// Its newest photos, at most [coverSize].
  final List<PhotoEntry> cover;

  /// The filter behind it, `null` if it is not a saved album.
  final SavedAlbum? saved;

  /// The picture of the tile if it is the album of a person (`PEO-6`).
  final FacePicture? face;
}

/// What "Other albums" and "People" are ordered by (`COL-19`, `PEO-8`).
enum AlbumField {
  /// Date of the newest photo.
  date(descendsFirst: true),

  /// Name.
  name(descendsFirst: false),

  /// Number of photos and videos.
  number(descendsFirst: true),

  /// Storage used.
  size(descendsFirst: true);

  const AlbumField({required this.descendsFirst});

  /// Whether the largest value comes first when the user chooses this order.
  final bool descendsFirst;
}

/// The order of "Other albums" and "People".
class AlbumOrder {
  /// Creates an order.
  const AlbumOrder(this.field, {required this.descending});

  /// Most photos first.
  static const initial = AlbumOrder(AlbumField.number, descending: true);

  /// What is sorted by.
  final AlbumField field;

  /// Whether the largest value comes first.
  final bool descending;

  /// The order after the user chose [chosen]. The current one is reversed.
  AlbumOrder choose(AlbumField chosen) =>
      AlbumOrder(chosen, descending: chosen == field ? !descending : chosen.descendsFirst);

  int _compare(Album a, Album b) {
    // Persons without a name come last among equals, and by name in both directions (PEO-8).
    final byHavingName = (a.name.isEmpty ? 1 : 0) - (b.name.isEmpty ? 1 : 0);
    if (field == AlbumField.name && byHavingName != 0) return byHavingName;
    final byName = foldText(a.name).compareTo(foldText(b.name));
    final order = switch (field) {
      AlbumField.date => a.newest.compareTo(b.newest),
      AlbumField.name => byName,
      AlbumField.number => a.count.compareTo(b.count),
      AlbumField.size => a.bytes.compareTo(b.bytes),
    };
    if (order != 0) return descending ? -order : order;
    if (byHavingName != 0) return byHavingName;
    if (byName != 0) return byName;
    final byCount = b.count.compareTo(a.count);
    return byCount != 0 ? byCount : a.id.key.compareTo(b.id.key);
  }
}

/// An album the user created with "+" (`COL-22`).
class CreatedAlbum {
  /// Creates it.
  const CreatedAlbum(this.folder, this.time);

  /// Its folder.
  final PhotoFolder folder;

  /// When, in milliseconds.
  final int time;
}

/// What the user decided about the Albums tab.
class AlbumChoices {
  /// Creates choices.
  const AlbumChoices({
    this.order = AlbumOrder.initial,
    this.frequent = const [],
    this.excluded = const {},
    this.created = const [],
    this.hiddenFromAll = const [],
  });

  /// Reads what [encode] wrote. Throws a [FormatException] for anything else.
  factory AlbumChoices.decode(String text) {
    Never refuse() => throw FormatException('Not album choices', text);
    List<String> strings(List<Object?> list) => [for (final item in list) item is String ? item : refuse()];
    (PhotoFolder, int) folder(Object? item) => switch (item) {
      [final String volume, final String path, final int number] => (
        PhotoFolder(volume: volume, path: path, count: 0),
        number,
      ),
      _ => refuse(),
    };
    if (jsonDecode(text) case {
      'version': 1,
      'order': final String field,
      'descending': final bool descending,
      'frequent': final List<Object?> frequent,
      'excluded': final List<Object?> excluded,
      'created': final List<Object?> created,
      'hiddenFromAll': final List<Object?> hidden,
    }) {
      return AlbumChoices(
        order: AlbumOrder(AlbumField.values.asNameMap()[field] ?? refuse(), descending: descending),
        frequent: strings(frequent),
        excluded: strings(excluded).toSet(),
        created: [for (final (folder, time) in created.map(folder)) CreatedAlbum(folder, time)],
        hiddenFromAll: [
          for (final (folder, count) in hidden.map(folder))
            PhotoFolder(volume: folder.volume, path: folder.path, count: count),
        ],
      );
    }
    refuse();
  }

  /// Order of "Other albums" and "People".
  final AlbumOrder order;

  /// Keys of the folders the user moved to "Frequently used", in that order.
  final List<String> frequent;

  /// Keys of the messengers the user moved to "Other albums".
  final Set<String> excluded;

  /// Albums the user created. They have a tile even without photos.
  final List<CreatedAlbum> created;

  /// Folders hidden from all apps, with the number of photos they had (`COL-23`).
  final List<PhotoFolder> hiddenFromAll;

  AlbumChoices _with({
    AlbumOrder? order,
    List<String>? frequent,
    Set<String>? excluded,
    List<CreatedAlbum>? created,
    List<PhotoFolder>? hiddenFromAll,
  }) => AlbumChoices(
    order: order ?? this.order,
    frequent: frequent ?? this.frequent,
    excluded: excluded ?? this.excluded,
    created: created ?? this.created,
    hiddenFromAll: hiddenFromAll ?? this.hiddenFromAll,
  );

  /// Choices with another [order].
  AlbumChoices ordered(AlbumOrder order) => _with(order: order);

  /// Choices with the album in "Frequently used" or in "Other albums" (`COL-10`). A [FixedAlbum] or a person stays.
  AlbumChoices withFrequent(AlbumId id, {required bool isFrequent}) {
    switch (id) {
      case FixedAlbumId() || PersonAlbumId():
        return this;
      case MessengerAlbumId(:final key):
        return _with(excluded: isFrequent ? ({...excluded}..remove(key)) : {...excluded, key});
      case FolderAlbumId(:final key) || SavedAlbumId(:final key):
        final others = frequent.where((other) => other != key);
        return _with(frequent: [...others, if (isFrequent) key]);
    }
  }

  /// Choices with a [folder] created at [time] in milliseconds.
  AlbumChoices withCreated(PhotoFolder folder, int time) =>
      _with(created: [...withoutCreated(folder).created, CreatedAlbum(folder, time)]);

  /// Choices in which [folder] is no album of the user's own.
  AlbumChoices withoutCreated(PhotoFolder folder) => _with(
    created: [
      for (final album in created)
        if (album.folder.key != folder.key) album,
    ],
  );

  /// Choices with [folder] hidden from all apps or not. Its count is remembered.
  AlbumChoices withHiddenFromAll(PhotoFolder folder, {required bool isHidden}) => _with(
    hiddenFromAll: [
      for (final other in hiddenFromAll)
        if (other.key != folder.key) other,
      if (isHidden) folder,
    ],
  );

  /// Choices after the saved album [from] became [to], or was deleted. It stays where it is.
  AlbumChoices savedMoved(SavedAlbumId from, SavedAlbumId? to) => _with(
    frequent: [
      for (final key in frequent)
        if (key != from.key) key else ?to?.key,
    ],
  );

  /// Choices after the folder [from] became [to]. Its subfolders moved with it.
  AlbumChoices renamed(PhotoFolder from, PhotoFolder to) {
    PhotoFolder moved(PhotoFolder folder) => movedFolder(folder, from: from, to: to);
    return _with(
      frequent: [for (final key in frequent) _movedKey(key, from, to)],
      created: [for (final album in created) CreatedAlbum(moved(album.folder), album.time)],
      hiddenFromAll: hiddenFromAll.map(moved).toList(),
    );
  }

  static String _movedKey(String key, PhotoFolder from, PhotoFolder to) {
    final (old, next) = (FolderAlbumId(from).key, FolderAlbumId(to).key);
    return key == old || key.startsWith('$old/') ? next + key.substring(old.length) : key;
  }

  /// Text form for the settings.
  String encode() => jsonEncode({
    'version': 1,
    'order': order.field.name,
    'descending': order.descending,
    'frequent': frequent,
    'excluded': excluded.toList(),
    'created': [
      for (final album in created) [album.folder.volume, album.folder.path, album.time],
    ],
    'hiddenFromAll': [
      for (final folder in hiddenFromAll) [folder.volume, folder.path, folder.count],
    ],
  });
}

/// The parts of the Albums tab (`COL-1`).
enum AlbumSection {
  /// "Frequently used".
  frequent,

  /// "Other albums".
  other,

  /// "People".
  people,
}

/// So many tiles of a part are shown at least before the others are left out (`COL-25`).
const int fewestTiles = 6;

/// How many tiles of a part are shown in [columns] columns: only whole rows (`COL-25`).
int tilesShownIn(int columns) => (fewestTiles / columns).ceil() * columns;

/// The three parts of the Albums tab (`COL-1`).
class AlbumBoard {
  /// Creates the parts.
  const AlbumBoard({required this.frequent, required this.other, this.people = const []});

  /// "Frequently used" (`COL-5`).
  final List<Album> frequent;

  /// "Other albums" (`COL-8`).
  final List<Album> other;

  /// "People" (`PEO-6`).
  final List<Album> people;

  /// The albums of [section].
  List<Album> of(AlbumSection section) => switch (section) {
    AlbumSection.frequent => frequent,
    AlbumSection.other => other,
    AlbumSection.people => people,
  };

  /// Only the albums of [section].
  AlbumBoard only(AlbumSection section) => AlbumBoard(
    frequent: section == AlbumSection.frequent ? frequent : const [],
    other: section == AlbumSection.other ? other : const [],
    people: section == AlbumSection.people ? people : const [],
  );

  /// Only the first [count] of "Other albums" and of "People" (`COL-25`).
  AlbumBoard shortened(int count) =>
      AlbumBoard(frequent: frequent, other: other.take(count).toList(), people: people.take(count).toList());

  /// All albums in the order shown.
  List<Album> get all => [...frequent, ...other, ...people];

  /// The album [id], or `null` if it has no tile.
  Album? find(AlbumId id) => all.where((album) => album.id == id).firstOrNull;

  /// The album [step] places after [id] in the order shown, `null` if there is none (`COL-26`).
  Album? beside(AlbumId id, int step) {
    final list = all;
    final index = list.indexWhere((album) => album.id == id);
    final place = index + step;
    return index < 0 || place < 0 || place >= list.length ? null : list[place];
  }

  /// Only the albums that fit [test].
  AlbumBoard where(bool Function(Album album) test) => AlbumBoard(
    frequent: frequent.where(test).toList(),
    other: other.where(test).toList(),
    people: people.where(test).toList(),
  );
}

/// Puts the folders of the library into albums (3.4). [contents] holds no hidden folder.
AlbumBoard arrangeAlbums(
  List<FolderContent> contents, {
  required LibraryOptions options,
  required AlbumChoices choices,
  PhotoGroup favourites = PhotoGroup.empty,
  PhotoGroup tagged = PhotoGroup.empty,
  PhotoGroup bin = PhotoGroup.empty,
  List<(SavedAlbum, PhotoGroup)> saved = const [],
  List<PersonContent> people = const [],
}) {
  final messengers = <Messenger, List<FolderContent>>{};
  final folders = <String, Album>{};
  for (final content in contents) {
    if (messengerOf(content.folder.path) case final messenger?) {
      messengers.putIfAbsent(messenger, () => []).add(content);
    } else if (!options.isInCameraTab(content.folder)) {
      final album = _album(FolderAlbumId(content.folder), '', [content]);
      folders[album.id.key] = album;
    }
  }
  for (final CreatedAlbum(:folder, :time) in choices.created) {
    final id = FolderAlbumId(folder);
    // The album of a folder that no app shows has a line in the settings instead of a tile (COL-23).
    final isHidden = options.isHidden(folder) || choices.hiddenFromAll.any((hidden) => isFolderIn(folder, hidden));
    if (isHidden || options.isInCameraTab(folder) || messengerOf(folder.path) != null) continue;
    folders.putIfAbsent(id.key, () => Album(id: id, name: '', count: 0, bytes: 0, newest: time, cover: const []));
  }
  final named = {
    ..._named(folders.values),
    for (final (album, content) in saved) album.id.key: _album(album.id, album.id.name, [content], saved: album),
  };
  final chats = [
    for (final messenger in Messenger.values)
      if (messengers[messenger] case final found?) _album(MessengerAlbumId(messenger), messenger.title, found),
  ];
  final everything = _album(const FixedAlbumId(FixedAlbum.everything), '', contents);
  final starred = _album(const FixedAlbumId(FixedAlbum.favourites), '', [favourites]);
  final withTags = _album(const FixedAlbumId(FixedAlbum.tagged), '', [tagged]);
  final deleted = _album(const FixedAlbumId(FixedAlbum.recycleBin), '', [bin]);
  final photos = _album(const FixedAlbumId(FixedAlbum.allPhotos), '', contents, kind: PhotoKind.image);
  final videos = _album(const FixedAlbumId(FixedAlbum.allVideos), '', contents, kind: PhotoKind.video);
  bool isExcluded(Album album) => choices.excluded.contains(album.id.key);
  final others = [
    ...chats.where(isExcluded),
    for (final MapEntry(:key, :value) in named.entries)
      if (!choices.frequent.contains(key)) value,
  ]..sort(choices.order._compare);
  return AlbumBoard(
    frequent: [
      if (starred.count > 0) starred,
      ...chats.where((album) => !isExcluded(album)),
      if (withTags.count > 0) withTags,
      if (photos.count > 0) photos,
      if (videos.count > 0) videos,
      for (final key in choices.frequent) ?named[key],
    ],
    // The bin is last in every order (COL-19).
    other: [if (everything.count > 0) everything, ...others, if (deleted.count > 0) deleted],
    people: [
      for (final PersonContent(:person, :name, :count, :bytes, :newest, :face) in personsWithAlbum(people))
        Album(
          id: PersonAlbumId(person),
          name: name ?? '',
          count: count,
          bytes: bytes,
          newest: newest,
          cover: [face.photo],
          face: face,
        ),
    ]..sort(choices.order._compare),
  );
}

Album _album(AlbumId id, String name, List<PhotoGroup> contents, {PhotoKind? kind, SavedAlbum? saved}) {
  final cover = [
    for (final content in contents)
      for (final photo in content.cover)
        if (kind == null || photo.entry.kind == kind) photo,
  ]..sort((a, b) => b.time.compareTo(a.time));
  var (count, bytes) = (0, 0);
  for (final content in contents) {
    count += switch (kind) {
      PhotoKind.image => content.images,
      PhotoKind.video => content.videos,
      null => content.images + content.videos,
    };
    bytes += content.bytes;
  }
  return Album(
    id: id,
    name: name,
    count: count,
    bytes: bytes,
    newest: cover.firstOrNull?.time ?? saved?.created ?? 0,
    cover: [for (final photo in cover.take(coverSize)) photo.entry],
    saved: saved,
  );
}

/// Gives each folder its name, with the parent folder if two would be called the same (`COL-4`).
Map<String, Album> _named(Iterable<Album> albums) {
  final names = {for (final album in albums) album.id.key: _folderName(album.id, parents: 0)};
  for (var parents = 1; parents <= 2; parents++) {
    final uses = <String, int>{};
    for (final name in names.values) {
      uses.update(name.toLowerCase(), (count) => count + 1, ifAbsent: () => 1);
    }
    for (final album in albums) {
      final key = album.id.key;
      if ((uses[names[key]?.toLowerCase()] ?? 0) > 1) names[key] = _folderName(album.id, parents: parents);
    }
  }
  return {
    for (final album in albums)
      album.id.key: Album(
        id: album.id,
        name: names[album.id.key] ?? '',
        count: album.count,
        bytes: album.bytes,
        newest: album.newest,
        cover: album.cover,
      ),
  };
}

/// With 0 [parents] the name alone, with 1 also the folder above, with 2 all there is.
String _folderName(AlbumId id, {required int parents}) {
  if (id is! FolderAlbumId) return '';
  final PhotoFolder(:path, :volume, :isInternal) = id.folder;
  // Photos directly in the storage itself are called after it.
  if (path.isEmpty) return isInternal ? '/' : volume;
  final parts = p.posix.split(path);
  return switch (parents) {
    0 => parts.last,
    1 => parts.skip(parts.length > 2 ? parts.length - 2 : 0).join('/'),
    _ => isInternal ? path : '$volume/$path',
  };
}
