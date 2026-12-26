import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// Knows the star of every photo, and shows a change before it is saved (6.2).
class PhotoStars extends ChangeNotifier {
  /// Creates the service.
  PhotoStars(this._photos);

  static final _log = Logger('PhotoStars');

  final PhotoRepository _photos;
  StreamSubscription<void>? _subscription;
  Map<PhotoId, PhotoMarks> _marks = const {};
  final _expected = <PhotoId, ({bool isFavourite, Object change})>{};
  int _request = 0;
  bool _disposed = false;

  /// Reads the stars and follows changes from then on.
  Future<void> load() async {
    _subscription = _photos.changes.listen((_) => unawaited(_read()));
    await _read();
  }

  Future<void> _read() async {
    final request = ++_request;
    try {
      final marks = await _photos.marks();
      if (_disposed || request != _request || mapEquals(marks, _marks)) return;
      _marks = marks;
      notifyListeners();
    } on Exception catch (e, s) {
      _log.severe('The stars could not be read', e, s);
    }
  }

  /// What the star of [id] shows.
  PhotoMarks of(PhotoId id) {
    final marks = _marks[id] ?? PhotoMarks.none;
    final expected = _expected[id];
    return expected == null ? marks : marks.withFavourite(isFavourite: expected.isFavourite);
  }

  /// The star that stands for several photos: filled if all are favourites.
  PhotoMarks ofAll(Iterable<PhotoId> ids) => PhotoMarks(
    isFavourite: ids.isNotEmpty && ids.every((id) => of(id).isFavourite),
    hasOtherTags: ids.any((id) => of(id).hasOtherTags || of(id).isFavourite),
  );

  /// Shows [ids] as favourites or not, while [save] is on its way (GAL-12). Whatever comes out, the stars then show what
  /// is stored.
  Future<T> showWhile<T>(List<PhotoId> ids, Future<T> Function() save, {required bool isFavourite}) async {
    final change = Object();
    for (final id in ids) {
      _expected[id] = (isFavourite: isFavourite, change: change);
    }
    notifyListeners();
    try {
      return await save();
    } finally {
      await _read();
      // A later tap may expect something else already.
      _expected.removeWhere((_, expected) => expected.change == change);
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
