import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/word_list.dart';

/// State of the search screen (8). Outlives rotation with its screen.
class PhotoSearchController extends ChangeNotifier {
  /// Creates the state. [initial] is the text of the search that is active; another word may follow (SEA-4).
  PhotoSearchController({required this._photos, required this._words, required this.order, required String initial})
    : text = TextEditingController(text: initial.trim().isEmpty ? '' : '${initial.trim()} ') {
    text
      ..selection = TextSelection.collapsed(offset: text.text.length)
      ..addListener(_onTyped);
    _words.addListener(notifyListeners);
    _changes = _photos.changes.listen((_) => unawaited(_find()));
    unawaited(_words.refresh());
    unawaited(_find());
  }

  static final _log = Logger('PhotoSearchController');

  /// How long to wait for the next letter (SEA-13).
  static const _pause = Duration(milliseconds: 300);

  final PhotoRepository _photos;
  final WordList _words;
  late final StreamSubscription<void> _changes;
  Timer? _timer;
  int _request = 0;
  String _lastText = '';
  bool _disposed = false;

  /// Order of the photos found (GAL-29).
  final SortOrder order;

  /// What is typed.
  final TextEditingController text;

  /// What is typed, without blanks around it.
  String get query => text.text.trim();

  /// The photos that fit [foundFor], `null` until they are known.
  PhotoList? get found => _found;
  PhotoList? _found;

  /// The search [found] belongs to.
  String get foundFor => _foundFor;
  String _foundFor = '';

  /// The search as a filter.
  PhotoSource get source => FilteredPhotos(PhotoFilter(words: _foundFor));

  /// Whether it is known that no photo fits what is typed.
  bool get isNothingFound => query.isNotEmpty && _foundFor == query && (_found?.isEmpty ?? false);

  /// The words that fit what is typed (SEA-6), `null` while they are collected.
  List<SearchWord>? get suggestions => switch (_words.words) {
    null => null,
    final words => suggestedWords(words, text.text),
  };

  void _onTyped() {
    if (text.text == _lastText) return;
    _lastText = text.text;
    _timer?.cancel();
    _timer = Timer(_pause, () => unawaited(_find()));
    notifyListeners();
  }

  /// Puts [word] in place of the unfinished one (SEA-7).
  void choose(String word) {
    final next = withWord(text.text, word);
    text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  Future<void> _find() async {
    final request = ++_request;
    final typed = query;
    PhotoList? found;
    if (typed.isNotEmpty) {
      try {
        found = await _photos.photos(FilteredPhotos(PhotoFilter(words: typed)), order);
      } on Exception catch (e, s) {
        _log.severe('The search failed', e, s);
        return;
      }
    }
    // A later request makes this answer worthless.
    if (_disposed || request != _request) return;
    _found = found;
    _foundFor = typed;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_changes.cancel());
    _words.removeListener(notifyListeners);
    text.dispose();
    super.dispose();
  }
}
