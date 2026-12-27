import 'dart:async';

/// A preview was not made, as nobody looks at it any more.
class PreviewUnwanted implements Exception {
  /// Creates the exception.
  const PreviewUnwanted();

  @override
  String toString() => 'PreviewUnwanted';
}

class _Request {
  _Request({required this.size, required this.burst, required this.isWanted});

  final int size;

  /// Previews asked for at the same moment, such as those of one screen, have the same number.
  final int burst;
  final bool Function()? isWanted;
  final turn = Completer<void>();

  /// Small previews are quick and fill the screen first. Then come those asked for last, in the order of the screen.
  bool isBefore(_Request other) => size == other.size ? burst > other.burst : size < other.size;
}

/// Makes the previews the user looks at before all others (`GAL-6`).
///
/// Fast scrolling passes hundreds of photos. Those that are out of view again are left out, so that the photos in view
/// need not wait for them.
class PreviewQueue {
  /// Creates a queue that makes [parallel] previews at the same time.
  PreviewQueue({required this.parallel}) {
    if (parallel < 1) throw ArgumentError.value(parallel, 'parallel', 'must be positive');
  }

  /// How many previews are made at the same time.
  final int parallel;

  final _waiting = <_Request>[];
  int _running = 0;
  int _burst = 0;
  bool _isBurst = false;

  /// Runs [make] for a preview of [size] when it is its turn.
  ///
  /// Throws [PreviewUnwanted] if [isWanted] says then that nobody needs it any more. Without [isWanted] it is always
  /// made.
  Future<T> add<T>(Future<T> Function() make, {required int size, bool Function()? isWanted}) async {
    if (!_isBurst) {
      _isBurst = true;
      _burst++;
      // All that is asked for at once is put in order before the first one starts.
      scheduleMicrotask(() {
        _isBurst = false;
        _startNext();
      });
    }
    final request = _Request(size: size, burst: _burst, isWanted: isWanted);
    _waiting.add(request);
    await request.turn.future;
    try {
      return await make();
    } finally {
      _running--;
      _startNext();
    }
  }

  void _startNext() {
    while (_running < parallel && _waiting.isNotEmpty) {
      final next = _waiting.reduce((first, other) => other.isBefore(first) ? other : first);
      _waiting.remove(next);
      if (next.isWanted?.call() ?? true) {
        _running++;
        next.turn.complete();
      } else {
        next.turn.completeError(const PreviewUnwanted());
      }
    }
  }
}
