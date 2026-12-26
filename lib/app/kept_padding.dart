import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Keeps the room for the system's bars while the viewer hides them, so that nothing jumps when it closes and the
/// photo flies back to its place (LOK-2).
class KeptPadding extends StatefulWidget {
  /// Creates the widget around [child].
  const KeptPadding({required this.child, super.key});

  /// The main screen.
  final Widget child;

  @override
  State<KeptPadding> createState() => _KeptPaddingState();
}

class _KeptPaddingState extends State<KeptPadding> {
  Size? _size;
  EdgeInsets _padding = EdgeInsets.zero;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final now = media.padding;
    // After the screen was turned or resized the bars lie elsewhere.
    final before = _size == media.size ? _padding : EdgeInsets.zero;
    _size = media.size;
    _padding = EdgeInsets.fromLTRB(
      math.max(before.left, now.left),
      math.max(before.top, now.top),
      math.max(before.right, now.right),
      math.max(before.bottom, now.bottom),
    );
    return MediaQuery(
      data: media.copyWith(padding: _padding),
      child: widget.child,
    );
  }
}
