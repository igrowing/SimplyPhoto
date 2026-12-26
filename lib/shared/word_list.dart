import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// The words of the library for the search (8.1). Kept while the app runs, so that the list opens instantly (SEA-12).
class WordList extends ChangeNotifier {
  /// Creates the service. The words are collected when they are needed first.
  WordList(this._photos) {
    _photos.changes.listen((_) {
      _isStale = true;
      // Nobody waits for them while the search is closed.
      if (hasListeners) unawaited(refresh());
    });
  }

  static final _log = Logger('WordList');

  final PhotoRepository _photos;
  bool _isStale = true;
  bool _isRunning = false;

  /// The words, `null` until they are known.
  List<SearchWord>? get words => _words;
  List<SearchWord>? _words;

  /// Collects the words again if photos changed since the last time.
  Future<void> refresh() async {
    if (_isRunning) return;
    _isRunning = true;
    try {
      while (_isStale) {
        _isStale = false;
        _words = await _photos.searchWords();
        notifyListeners();
      }
    } on Exception catch (e, s) {
      // Searching works without the list.
      _log.severe('The words could not be collected', e, s);
      _words ??= const [];
      notifyListeners();
    } finally {
      _isRunning = false;
    }
  }
}
