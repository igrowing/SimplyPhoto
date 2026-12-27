import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Keeps the room for the system's bars while the viewer lies over this screen and hides them, so that nothing jumps
/// when it closes and the photo flies back to its place (LOK-2).
///
/// If the bars hide while the screen itself is shown, the room goes with them (GAL-39).
class KeptPadding extends StatefulWidget {
  /// Creates the widget around [child].
  const KeptPadding({required this.child, super.key});

  /// How long the bars may take to come back after the viewer closed.
  static const grace = Duration(milliseconds: 600);

  /// The screen.
  final Widget child;

  @override
  State<KeptPadding> createState() => _KeptPaddingState();
}

class _KeptPaddingState extends State<KeptPadding> {
  Size? _size;
  EdgeInsets _padding = EdgeInsets.zero;
  bool _isCovered = false;
  Timer? _grace;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCovered = !(ModalRoute.of(context)?.isCurrent ?? true);
    if (isCovered != _isCovered) {
      _isCovered = isCovered;
      _grace?.cancel();
      _grace = isCovered ? null : Timer(KeptPadding.grace, () => setState(() => _grace = null));
    }
  }

  @override
  void dispose() {
    _grace?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final now = media.padding;
    // After the screen was turned or resized the bars lie elsewhere.
    final isKept = (_isCovered || _grace != null) && _size == media.size;
    final before = isKept ? _padding : EdgeInsets.zero;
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
