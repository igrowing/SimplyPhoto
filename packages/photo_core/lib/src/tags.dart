import 'dart:convert';

/// The tag that makes a photo a favourite, in every language (`TAG-2`).
const favoriteTag = 'favorite';

final _separator = RegExp(r'[,;:|/\\\x00-\x1f]');
final _betweenTags = RegExp(r'[,;\n]');

/// Whether two tags are the same. Upper and lower case do not matter.
bool isSameTag(String a, String b) => a.toLowerCase() == b.toLowerCase();

/// Whether [tags] make a photo a favourite.
bool hasFavorite(Iterable<String> tags) => tags.any((tag) => isSameTag(tag, favoriteTag));

/// [tags] without blanks around them, empty ones and repetitions.
List<String> distinctTags(Iterable<String> tags) {
  final seen = <String>{};
  return [
    for (final tag in tags.map((tag) => tag.trim()))
      if (tag.isNotEmpty && seen.add(tag.toLowerCase())) tag,
  ];
}

/// Whether [text] can be a tag (`TAG-1`).
bool isTag(String text) => text.trim().isNotEmpty && !text.contains(_separator);

/// The tags in a [text] typed with commas between them, or `null` if one of them cannot be a tag (`TAG-1`).
List<String>? parseTags(String text) {
  final tags = distinctTags(text.split(_betweenTags));
  return tags.every(isTag) ? tags : null;
}

/// The hashtags in a [text], without `#`.
List<String> hashtagsOf(String text) => distinctTags([
  for (final match in RegExp(r'(?:^|\s)#([\p{L}\p{M}\p{N}_]+)', unicode: true).allMatches(text)) ?match[1],
]);

/// The list of tags as a tree (`TAG-6`). Immutable.
///
/// A place in the tree is a path such as `Places/Italy/Rome`. It only orders the list: a photo stores `Rome`.
class TagTree {
  /// Creates a tree with [paths] and everything above them.
  factory TagTree(Iterable<String> paths) {
    final all = <String, String>{};
    for (final path in paths) {
      var above = '';
      for (final name in path.split('/').map((name) => name.trim())) {
        if (name.isEmpty) continue;
        final whole = above.isEmpty ? name : '$above/$name';
        above = all.putIfAbsent(whole.toLowerCase(), () => whole);
      }
    }
    // A blank sorts before every other character, so children directly follow their parent.
    String order(String path) => path.toLowerCase().replaceAll('/', '\u0000');
    return TagTree._(List.unmodifiable(all.values.toList()..sort((a, b) => order(a).compareTo(order(b)))));
  }

  const TagTree._(this.paths);

  /// Reads the text form (`requirements.md`, 26.5). Lines that cannot be a tag are left out.
  factory TagTree.decode(String text) {
    final paths = <String>[];
    final open = <({int indent, String path})>[];
    for (final line in const LineSplitter().convert(text.replaceFirst('\uFEFF', ''))) {
      final name = line.trim();
      if (name.startsWith('#') || !isTag(name)) continue;
      final indent = line.length - line.trimLeft().length;
      while (open.isNotEmpty && open.last.indent >= indent) {
        open.removeLast();
      }
      final path = open.isEmpty ? name : '${open.last.path}/$name';
      open.add((indent: indent, path: path));
      paths.add(path);
    }
    return TagTree(paths);
  }

  /// All places, each parent directly before its children.
  final List<String> paths;

  /// The tag at the place [path].
  static String nameOf(String path) => path.substring(path.lastIndexOf('/') + 1);

  /// The place above [path], `null` at the top.
  static String? parentOf(String path) {
    final end = path.lastIndexOf('/');
    return end < 0 ? null : path.substring(0, end);
  }

  /// Whether [path] is [other] or below it.
  static bool isIn(String path, String other) =>
      isSameTag(path, other) || path.toLowerCase().startsWith('${other.toLowerCase()}/');

  /// All places below [path].
  List<String> below(String path) => [
    for (final other in paths)
      if (isIn(other, path) && !isSameTag(other, path)) other,
  ];

  /// Whether [tag] is anywhere in the list.
  bool hasTag(String tag) => paths.any((path) => isSameTag(nameOf(path), tag));

  /// The place [path] as written in the list, or `null` if there is none.
  String? find(String path) => paths.where((other) => isSameTag(other, path)).firstOrNull;

  /// The places meant by [input] below [parent] (12.4): `Italy/Rome` is two levels, commas separate several tags, a
  /// leading `/` starts at the top. `null` if a name is empty or cannot be a tag.
  static List<String>? parseNew(String input, {String? parent}) {
    final found = <String>[];
    for (final part in input.split(_betweenTags).map((part) => part.trim())) {
      if (part.isEmpty) continue;
      final isFromTop = part.startsWith('/');
      final names = part.substring(isFromTop ? 1 : 0).split('/').map((name) => name.trim()).toList();
      if (!names.every((name) => isTag(name) && !name.startsWith('#'))) return null;
      found.add([if (parent != null && !isFromTop) parent, ...names].join('/'));
    }
    return found.isEmpty ? null : found;
  }

  /// The list with [added] places.
  TagTree adding(Iterable<String> added) => TagTree([...paths, ...added]);

  /// The list without [path]. Its children are removed too, or move up.
  TagTree removing(String path, {required bool withChildren}) => TagTree([
    for (final other in paths)
      if (!isIn(other, path))
        other
      else if (!withChildren && !isSameTag(other, path))
        [?parentOf(path), other.substring(path.length + 1)].join('/'),
  ]);

  /// The list with [from] and everything below it at the place [to]. What is there already stays.
  TagTree moving(String from, String to) =>
      TagTree([for (final other in paths) isIn(other, from) ? to + other.substring(from.length) : other]);

  /// The list with a copy of [path] and everything below it below [parent], or at the top.
  TagTree copying(String path, {required String? parent}) => adding([
    for (final other in paths)
      if (isIn(other, path)) [?parent, nameOf(path) + other.substring(path.length)].join('/'),
  ]);

  /// The list with all [tags] of photos. Those it does not know come below [group] (`TAG-5`).
  TagTree withTagsOfPhotos(Iterable<String> tags, {required String group}) {
    final known = {for (final path in paths) nameOf(path).toLowerCase(), favoriteTag};
    final missing = [
      for (final tag in tags)
        if (isTag(tag) && !tag.trim().startsWith('#') && known.add(tag.trim().toLowerCase())) '$group/${tag.trim()}',
    ];
    return missing.isEmpty ? this : adding(missing);
  }

  /// Text form (`requirements.md`, 26.5).
  String encode() => [
    '# SimplyPhoto tags. One tag per line. An indented tag belongs to the tag above it.',
    for (final path in paths) '\t' * '/'.allMatches(path).length + nameOf(path),
    '',
  ].join('\n');
}
