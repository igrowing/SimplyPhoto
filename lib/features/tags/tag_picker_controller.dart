import 'package:flutter/foundation.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/tag_list.dart';

/// How many of the photos have a tag (TAG-10).
enum TagPresence {
  /// None of them.
  none,

  /// Some of them.
  some,

  /// All of them.
  all,
}

/// What the user decided about a tag. Adding and removing exclude each other (TAG-9).
enum TagDecision {
  /// All photos get it.
  add,

  /// No photo keeps it.
  remove,
}

/// The tags to add to and to remove from the photos.
typedef TagChoice = ({List<String> added, List<String> removed});

/// A tag that was cut or copied.
typedef CutTag = ({String path, bool isCut});

/// State of the tag picker (12.3). Outlives rotation with its screen (TAG-14).
class TagPickerController extends ChangeNotifier {
  /// Creates the state for [total] photos, of which [counts] tells how many have each tag.
  TagPickerController({
    required this._list,
    required Map<String, int> counts,
    required this.total,
    List<String> added = const [],
  }) : _counts = {for (final MapEntry(:key, :value) in counts.entries) key.toLowerCase(): value},
       _names = {for (final name in counts.keys) name.toLowerCase(): name} {
    for (final tag in added) {
      _names.putIfAbsent(tag.toLowerCase(), () => tag);
      _decisions[tag.toLowerCase()] = TagDecision.add;
    }
    _list.addListener(notifyListeners);
  }

  final TagList _list;

  /// Number of photos the tags are chosen for.
  final int total;
  final Map<String, int> _counts;
  final Map<String, String> _names;
  final _decisions = <String, TagDecision>{};

  /// Text of the filter.
  String get filter => _list.filter;

  /// Whether only bookmarked tags are shown.
  bool get showsBookmarkedOnly => _list.showsBookmarkedOnly;

  /// The tag that was cut or copied and can be pasted.
  CutTag? get cut => _cut;
  CutTag? _cut;

  /// Remembers a tag to paste it elsewhere.
  set cut(CutTag? value) {
    _cut = value;
    notifyListeners();
  }

  /// Number of photos with [tag].
  int countOf(String tag) => _counts[tag.toLowerCase()] ?? 0;

  /// How many of the photos have [tag].
  TagPresence presenceOf(String tag) => switch (countOf(tag)) {
    0 => TagPresence.none,
    final count when count < total => TagPresence.some,
    _ => TagPresence.all,
  };

  /// What was decided about [tag], `null` if nothing.
  TagDecision? decisionOf(String tag) => _decisions[tag.toLowerCase()];

  /// Whether [decision] makes sense for [tag] (TAG-10).
  bool canDecide(String tag, TagDecision decision) => switch (decision) {
    TagDecision.add => presenceOf(tag) != TagPresence.all,
    TagDecision.remove => presenceOf(tag) != TagPresence.none,
  };

  /// Decides about the tag at [path], or takes the same decision back. With its parents on a long press (TAG-11).
  void decide(String path, TagDecision decision, {bool withParents = false}) {
    final isTakenBack = decisionOf(TagTree.nameOf(path)) == decision;
    for (String? place = path; place != null; place = withParents ? TagTree.parentOf(place) : null) {
      final name = TagTree.nameOf(place);
      final key = name.toLowerCase();
      if (isTakenBack) {
        _decisions.remove(key);
      } else if (canDecide(name, decision)) {
        _names.putIfAbsent(key, () => name);
        _decisions[key] = decision;
      }
    }
    notifyListeners();
  }

  /// Bookmarks the place [path] or takes that back, with its parents on a long press.
  Future<void> toggleBookmark(String path, {bool withParents = false}) {
    final isOn = !_list.isBookmarked(path);
    final paths = {..._list.bookmarks};
    for (String? place = path; place != null; place = withParents ? TagTree.parentOf(place) : null) {
      if (isOn) {
        paths.add(place);
      } else {
        paths.remove(place);
      }
    }
    return _list.setBookmarks(paths);
  }

  /// Whether the place [path] is bookmarked.
  bool isBookmarked(String path) => _list.isBookmarked(path);

  /// Shows only tags that contain [text] (TAG-12).
  Future<void> setFilter(String text) {
    final done = _list.setFilter(text);
    notifyListeners();
    return done;
  }

  /// Shows bookmarked tags only, or all.
  Future<void> setBookmarkedOnly({required bool value}) {
    final done = _list.setBookmarkedOnly(value: value);
    notifyListeners();
    return done;
  }

  /// The places to show. Tags that matter for the photos stay while filtering (TAG-12). Tags of the photos that the
  /// list cannot hold come last.
  List<String> get shown {
    final paths = _list.tree.paths;
    final text = filter.trim().toLowerCase();
    bool matters(String name) => countOf(name) > 0 || decisionOf(name) != null;
    final listed = {for (final path in paths) TagTree.nameOf(path).toLowerCase()};
    return [
      for (final path in paths)
        if (matters(TagTree.nameOf(path)) ||
            isBookmarked(path) ||
            !showsBookmarkedOnly && TagTree.nameOf(path).toLowerCase().contains(text))
          path,
      for (final MapEntry(:key, value: name) in _names.entries)
        if (!listed.contains(key) && key != favoriteTag && matters(name)) name,
    ];
  }

  /// Whether some tag contains the text of the filter (TAG-15).
  bool get hasMatch {
    final text = filter.trim().toLowerCase();
    return text.isEmpty || _list.tree.paths.any((path) => TagTree.nameOf(path).toLowerCase().contains(text));
  }

  /// A tag was renamed in all photos: [from] is [to] now, or gone.
  void renamed(String from, String? to) {
    final key = from.toLowerCase();
    final (count, decision) = (_counts.remove(key), _decisions.remove(key));
    _names.remove(key);
    if (to != null) {
      _names[to.toLowerCase()] = to;
      if (count != null) _counts.update(to.toLowerCase(), (old) => old > count ? old : count, ifAbsent: () => count);
      if (decision != null) _decisions[to.toLowerCase()] = decision;
    }
    notifyListeners();
  }

  /// What was decided.
  TagChoice get choice {
    List<String> tags(TagDecision wanted) => [
      for (final MapEntry(:key, value: decision) in _decisions.entries)
        if (decision == wanted) _names[key] ?? key,
    ];
    return (added: tags(TagDecision.add), removed: tags(TagDecision.remove));
  }

  @override
  void dispose() {
    _list.removeListener(notifyListeners);
    super.dispose();
  }
}
