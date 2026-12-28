import 'package:photo_core/src/albums.dart';
import 'package:photo_core/src/photo_filter.dart';
import 'package:photo_core/src/tags.dart';

/// What a condition of a filter is about (`MAP-20`).
enum ConditionKind {
  /// The tag `favorite`.
  favourites,

  /// Words.
  text,

  /// A folder or a part of a path.
  folder,

  /// An album.
  album,

  /// Tags a photo has, has not, or none at all.
  tag,

  /// Days of taking or of modifying.
  date,

  /// A part of the earth, or no position.
  area,

  /// Nothing recognized, stars, or only photos or videos.
  other,
}

/// One condition of a filter.
class FilterCondition {
  /// Creates it.
  const FilterCondition(this.kind, {required this.only, required this.rest});

  /// What it is about.
  final ConditionKind kind;

  /// A filter with this condition alone.
  final PhotoFilter only;

  /// The filter without it.
  final PhotoFilter rest;
}

/// The conditions of [filter] one by one.
List<FilterCondition> conditionsOf(PhotoFilter filter) {
  final all = filter.toJson();
  FilterCondition condition(ConditionKind kind, List<String> keys) => FilterCondition(
    kind,
    only: PhotoFilter.fromJson({for (final key in keys) key: ?all[key]}),
    rest: PhotoFilter.fromJson({
      for (final MapEntry(:key, :value) in all.entries)
        if (!keys.contains(key)) key: value,
    }),
  );

  FilterCondition tag(String key, List<String> tags, int index) => FilterCondition(
    key == 'withTags' && isSameTag(tags[index], favoriteTag) ? ConditionKind.favourites : ConditionKind.tag,
    only: PhotoFilter.fromJson({
      key: [tags[index]],
    }),
    rest: PhotoFilter.fromJson({
      for (final MapEntry(key: other, :value) in all.entries)
        if (other != key) other: value,
      if (tags.length > 1) key: [...tags]..removeAt(index),
    }),
  );

  bool has(String key) => all.containsKey(key);
  final placeKind = switch (filter.album) {
    FixedAlbumId(album: FixedAlbum.favourites) => ConditionKind.favourites,
    null || FolderAlbumId() => ConditionKind.folder,
    _ => ConditionKind.album,
  };
  return [
    if (has('place') || has('album')) condition(placeKind, const ['place', 'album']),
    if (has('words')) condition(ConditionKind.text, const ['words']),
    // "These tags or none" is one condition.
    if (filter.isUntagged)
      condition(ConditionKind.tag, const ['withTags', 'untagged'])
    else
      for (var i = 0; i < filter.withTags.length; i++) tag('withTags', filter.withTags, i),
    for (var i = 0; i < filter.withoutTags.length; i++) tag('withoutTags', filter.withoutTags, i),
    if (has('withoutLabels')) condition(ConditionKind.other, const ['withoutLabels']),
    if (!filter.taken.isEmpty) condition(ConditionKind.date, const ['takenFrom', 'takenTo']),
    if (!filter.modified.isEmpty) condition(ConditionKind.date, const ['modifiedFrom', 'modifiedTo']),
    if (filter.isWithoutPosition || !filter.area.isEmpty)
      condition(ConditionKind.area, const ['south', 'north', 'west', 'east', 'withoutPosition']),
    if (has('minRating')) condition(ConditionKind.other, const ['minRating']),
    if (has('kind')) condition(ConditionKind.other, const ['kind']),
  ];
}

/// [filter] without the conditions [removed], each given as [FilterCondition.only] (`MAP-21`).
PhotoFilter filterWithout(PhotoFilter filter, Iterable<PhotoFilter> removed) {
  var rest = filter;
  for (final gone in removed) {
    rest = conditionsOf(rest).where((condition) => condition.only == gone).firstOrNull?.rest ?? rest;
  }
  return rest;
}
