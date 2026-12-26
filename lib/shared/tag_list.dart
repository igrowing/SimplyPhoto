import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/platform/text_file.dart';

/// The list of tags the user can choose from, and which of them are bookmarked (12.2).
class TagList extends ChangeNotifier {
  /// Creates the service.
  TagList({required this._photos, required this._store, required this._file});

  static final _log = Logger('TagList');
  static const _bookmarksKey = 'tags.bookmarks';
  static const _filterKey = 'tags.filter';
  static const _bookmarkedOnlyKey = 'tags.bookmarkedOnly';

  final PhotoRepository _photos;
  final SettingsStore _store;
  final TextFile _file;
  bool _isLoaded = false;

  /// The tags.
  TagTree get tree => _tree;
  TagTree _tree = TagTree(const []);

  /// Places in the tree the user bookmarked.
  Set<String> get bookmarks => _bookmarks;
  Set<String> _bookmarks = const {};

  /// The last text in the picker's filter (TAG-13).
  String get filter => _filter;
  String _filter = '';

  /// Whether the picker shows bookmarked tags only.
  bool get showsBookmarkedOnly => _showsBookmarkedOnly;
  bool _showsBookmarkedOnly = false;

  /// Reads the list, or creates it with [startGroups] (TAG-7), and adds the tags of photos below [unsorted] (TAG-5).
  ///
  /// Throws an [Exception] if the list cannot be read. It is then not replaced.
  Future<void> open({required List<String> startGroups, required String unsorted}) async {
    if (!_isLoaded) {
      final (text, bookmarks, filter, only) = await (
        _file.read(),
        _store.read(_bookmarksKey),
        _store.read(_filterKey),
        _store.read(_bookmarkedOnlyKey),
      ).wait;
      _tree = text == null ? TagTree(startGroups) : TagTree.decode(text);
      _bookmarks = _decodeBookmarks(bookmarks);
      _filter = filter ?? '';
      _showsBookmarkedOnly = only == 'true';
      _isLoaded = true;
    }
    final counts = await _photos.tagCounts();
    final tree = _tree.withTagsOfPhotos(counts.keys, group: unsorted);
    if (identical(tree, _tree)) return notifyListeners();
    await setTree(tree);
  }

  static Set<String> _decodeBookmarks(String? text) {
    if (text == null) return const {};
    try {
      if (jsonDecode(text) case final List<Object?> list) return {...list.whereType<String>()};
    } on FormatException catch (e, s) {
      _log.warning('The bookmarks of tags are damaged and are not used', e, s);
    }
    return const {};
  }

  /// Changes the list. Throws an [Exception] if it cannot be saved.
  Future<void> setTree(TagTree tree) async {
    await _file.write(tree.encode());
    _tree = tree;
    final left = {for (final path in _bookmarks) ?tree.find(path)};
    if (setEquals(left, _bookmarks)) return notifyListeners();
    await setBookmarks(left);
  }

  /// Moves [from] and everything below it to [to] (12.4).
  Future<void> move(String from, String to) async {
    final moved = {for (final path in _bookmarks) TagTree.isIn(path, from) ? to + path.substring(from.length) : path};
    final tree = _tree.moving(from, to);
    await _file.write(tree.encode());
    _tree = tree;
    await setBookmarks({for (final path in moved) ?tree.find(path)});
  }

  /// Whether the place [path] is bookmarked.
  bool isBookmarked(String path) => _bookmarks.contains(path);

  /// Changes the bookmarks.
  Future<void> setBookmarks(Set<String> paths) {
    _bookmarks = paths;
    notifyListeners();
    return _store.write(_bookmarksKey, jsonEncode(paths.toList()));
  }

  /// Remembers the text of the filter.
  Future<void> setFilter(String text) {
    _filter = text;
    return _store.write(_filterKey, text);
  }

  /// Remembers whether only bookmarked tags are shown.
  Future<void> setBookmarkedOnly({required bool value}) {
    _showsBookmarkedOnly = value;
    return _store.write(_bookmarkedOnlyKey, '$value');
  }
}
