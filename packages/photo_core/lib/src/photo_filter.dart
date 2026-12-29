import 'dart:convert';

import 'package:photo_core/src/albums.dart';
import 'package:photo_core/src/library_options.dart';
import 'package:photo_core/src/messengers.dart';
import 'package:photo_core/src/photo.dart';
import 'package:photo_core/src/sort_order.dart';
import 'package:photo_core/src/text_format.dart';

/// Extension of the files that hold a saved album (`requirements.md`, 26.3).
const savedAlbumExtension = '.spalbum';

final _blanks = RegExp(r'\s+');
final _day = RegExp(r'^(\d{4})-(\d\d)-(\d\d)$');

/// The words of a typed search in lower case. All of them must match (`SEA-2`).
List<String> searchedWords(String text) => {
  for (final word in text.toLowerCase().split(_blanks))
    if (word.isNotEmpty) word,
}.toList();

/// Reads a day written as `yyyy-MM-dd`, as midnight UTC. `null` for anything else, also for a day that does not exist.
DateTime? parseDay(String text) {
  final match = _day.firstMatch(text.trim());
  if (match == null) return null;
  final day = DateTime.parse('${match[0]}T00:00:00Z');
  // The library turns the 31st of April into the 1st of May.
  return formatDay(day) == match[0] ? day : null;
}

/// A range of whole days (`FIL-2`), open at an end that is `null`.
class DayRange {
  /// Creates a range from [from] to [to], both included and both midnight UTC.
  const DayRange({this.from, this.to});

  /// The first day.
  final DateTime? from;

  /// The last day.
  final DateTime? to;

  /// Whether every date is in it.
  bool get isEmpty => from == null && to == null;

  @override
  bool operator ==(Object other) => other is DayRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// A part of the earth in degrees, open at an end that is `null`.
class PhotoArea {
  /// Creates the area.
  const PhotoArea({this.south, this.north, this.west, this.east});

  /// Smallest latitude.
  final double? south;

  /// Largest latitude.
  final double? north;

  /// Longitude it begins with. Larger than [east] if the area crosses the 180th meridian.
  final double? west;

  /// Longitude it ends with.
  final double? east;

  /// Whether every position is in it.
  bool get isEmpty => south == null && north == null && west == null && east == null;

  @override
  bool operator ==(Object other) =>
      other is PhotoArea && other.south == south && other.north == north && other.west == west && other.east == east;

  @override
  int get hashCode => Object.hash(south, north, west, east);
}

/// Conditions that all apply together (`FIL-1`). The only form in which a filter or a search travels (14.1, 26.3).
class PhotoFilter {
  /// Creates a filter. Without arguments it fits every photo.
  const PhotoFilter({
    this.place = '',
    this.album,
    this.words = '',
    this.withTags = const [],
    this.withoutTags = const [],
    this.isUntagged = false,
    this.isWithoutLabels = false,
    this.taken = const DayRange(),
    this.modified = const DayRange(),
    this.area = const PhotoArea(),
    this.isWithoutPosition = false,
    this.minRating = 0,
    this.kind,
  });

  /// Reads what [toJson] made. Throws a [FormatException] for anything else, also for a condition it does not know.
  factory PhotoFilter.fromJson(Object? json) {
    Never refuse(Object? what) => throw FormatException('Not a filter: $what');
    if (json is! Map<String, Object?>) refuse('no conditions');
    final left = {...json};
    T? take<T extends Object>(String key) {
      final value = left.remove(key);
      return value is T? ? value : refuse(key);
    }

    List<String> strings(String key) => [
      for (final item in take<List<Object?>>(key) ?? const []) item is String ? item : refuse(key),
    ];
    DateTime? day(String key) => switch (take<String>(key)) {
      null => null,
      final text => parseDay(text) ?? refuse(key),
    };
    double? degrees(String key, double limit) => switch (take<num>(key)) {
      null => null,
      final value => value.abs() <= limit ? value.toDouble() : refuse(key),
    };
    final rating = take<int>('minRating') ?? 0;
    if (rating < 0 || rating > 5) refuse('minRating');
    final filter = PhotoFilter(
      place: take<String>('place') ?? '',
      album: switch (left.remove('album')) {
        null => null,
        final Object value => _albumFrom(value) ?? refuse('album'),
      },
      words: take<String>('words') ?? '',
      withTags: strings('withTags'),
      withoutTags: strings('withoutTags'),
      isUntagged: take<bool>('untagged') ?? false,
      isWithoutLabels: take<bool>('withoutLabels') ?? false,
      taken: DayRange(from: day('takenFrom'), to: day('takenTo')),
      modified: DayRange(from: day('modifiedFrom'), to: day('modifiedTo')),
      area: PhotoArea(
        south: degrees('south', 90),
        north: degrees('north', 90),
        west: degrees('west', 180),
        east: degrees('east', 180),
      ),
      isWithoutPosition: take<bool>('withoutPosition') ?? false,
      minRating: rating,
      kind: switch (take<String>('kind')) {
        null => null,
        final name => PhotoKind.values.asNameMap()[name] ?? refuse('kind'),
      },
    );
    if (left.isNotEmpty) refuse(left.keys.first);
    return filter;
  }

  /// Name of an album, or part of a path (`FIL-10`).
  final String place;

  /// The one album [place] stands for, if the user chose it or it is built in. Otherwise [place] is looked up by name.
  final AlbumId? album;

  /// Words that must all occur (`SEA-2`).
  final String words;

  /// Tags a photo must have.
  final List<String> withTags;

  /// Tags a photo must not have.
  final List<String> withoutTags;

  /// Only photos without tags. Together with [withTags]: photos with those tags or without any.
  final bool isUntagged;

  /// Only photos in which nothing was recognized (18). Those that still wait for it do not count.
  final bool isWithoutLabels;

  /// Days on which it was taken, by the clock at that place.
  final DayRange taken;

  /// Days on which its file was modified, by the clock of the phone.
  final DayRange modified;

  /// Where it was taken.
  final PhotoArea area;

  /// Only photos without a position.
  final bool isWithoutPosition;

  /// Fewest stars, 0 for all.
  final int minRating;

  /// Only images or only videos, `null` for both.
  final PhotoKind? kind;

  /// Whether it fits every photo.
  bool get isEmpty => this == const PhotoFilter();

  /// The same without a condition for the [kind].
  PhotoFilter withoutKind() => PhotoFilter.fromJson(toJson()..remove('kind'));

  /// The conditions as JSON. Those that do not restrict are left out.
  Map<String, Object?> toJson() {
    String? day(DateTime? value) => value == null ? null : formatDay(value);
    final all = <String, Object?>{
      'place': place.trim().isEmpty ? null : place,
      'album': switch (album) {
        null => null,
        final album => _albumToJson(album),
      },
      'words': words.trim().isEmpty ? null : words,
      'withTags': withTags.isEmpty ? null : withTags,
      'withoutTags': withoutTags.isEmpty ? null : withoutTags,
      'untagged': isUntagged ? true : null,
      'withoutLabels': isWithoutLabels ? true : null,
      'takenFrom': day(taken.from),
      'takenTo': day(taken.to),
      'modifiedFrom': day(modified.from),
      'modifiedTo': day(modified.to),
      'south': area.south,
      'north': area.north,
      'west': area.west,
      'east': area.east,
      'withoutPosition': isWithoutPosition ? true : null,
      'minRating': minRating == 0 ? null : minRating,
      'kind': kind?.name,
    };
    return {for (final MapEntry(:key, :value) in all.entries) key: ?value};
  }

  static Object? _albumToJson(AlbumId album) => switch (album) {
    FixedAlbumId(:final album) => {'fixed': album.name},
    MessengerAlbumId(:final messenger) => {'messenger': messenger.name},
    FolderAlbumId(:final folder) => {
      'folder': [folder.volume, folder.path],
    },
    // Its conditions are used, not the album itself (ALB-4).
    // A person is found by name (PEO-12).
    SavedAlbumId() || PersonAlbumId() => throw ArgumentError.value(album.key, 'album', 'cannot be a condition'),
  };

  static AlbumId? _albumFrom(Object json) {
    if (json is! Map<String, Object?> || json.length != 1) return null;
    switch (json) {
      case {'fixed': final String name}:
        final album = FixedAlbum.values.asNameMap()[name];
        return album == null ? null : FixedAlbumId(album);
      case {'messenger': final String name}:
        final messenger = Messenger.values.asNameMap()[name];
        return messenger == null ? null : MessengerAlbumId(messenger);
      case {'folder': [final String volume, final String path]}:
        return FolderAlbumId(PhotoFolder(volume: volume, path: path, count: 0));
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is PhotoFilter && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// A filter and an order that the user saved as an album (14.2).
class SavedAlbum {
  /// Creates it.
  const SavedAlbum({required this.id, required this.filter, required this.order, required this.created});

  /// Its file.
  final SavedAlbumId id;

  /// Which photos it shows.
  final PhotoFilter filter;

  /// The order in which it opens (`TAB-3`).
  final SortOrder order;

  /// When its file was written, in milliseconds.
  final int created;
}

/// The content of an album file (`requirements.md`, 26.3).
///
/// Version 2 added [PhotoFilter.isWithoutLabels]. Files without it stay readable for older versions of the app.
String encodeSavedAlbum(PhotoFilter filter, SortOrder order) =>
    '${const JsonEncoder.withIndent('  ').convert({'version': filter.isWithoutLabels ? 2 : 1, 'filter': filter.toJson(), 'order': order.encode()})}\n';

/// Reads an album file. Throws a [FormatException] if anything in it is unknown.
(PhotoFilter, SortOrder) decodeSavedAlbum(String text) {
  if (jsonDecode(text)
      case {'version': 1 || 2, 'filter': final Object? filter, 'order': final String order} &&
          final Map<String, Object?> all
      when all.length == 3) {
    return (PhotoFilter.fromJson(filter), SortOrder.decode(order));
  }
  throw const FormatException('Not an album file of a known version');
}

/// A typed part of a path (`requirements.md`, 14.1). `%` stands for any text. Without `/` it may be anywhere in the
/// path. With one it begins at the beginning of a folder's name, and with a leading one at the root.
class PathPattern {
  /// Creates the pattern from what was typed.
  PathPattern(String text) : _expression = _compile(text.trim());

  final RegExp _expression;

  static RegExp _compile(String text) {
    final body = text.split('%').map(RegExp.escape).join('.*');
    final start = !text.contains('/')
        ? ''
        : text.startsWith('/')
        ? '^'
        : '(?:^|/)';
    return RegExp('$start$body', caseSensitive: false, unicode: true, dotAll: true);
  }

  /// Whether the [path] below the root of its storage fits.
  bool fits(String path) => _expression.hasMatch('/$path');
}

/// Whether the user's text [place] is the name of [folder]'s album, so that the filter covers that album and no
/// subfolders (`FIL-10`).
bool isNamedFolder(PhotoFolder folder, String place) =>
    folder.path.isNotEmpty &&
    folder.path.substring(folder.path.lastIndexOf('/') + 1).toLowerCase() == place.trim().toLowerCase();

/// The path condition for everything in [folder] and below it (14.1).
String pathCondition(PhotoFolder folder) => folder.path.isEmpty ? '/' : '/${folder.path}/';
