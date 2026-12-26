import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// Two fingertips that show how to turn a photo, twice, with a caption (VIE-10).
class TwistHint extends StatefulWidget {
  /// Creates the hint. [onDone] is called when it was played.
  const TwistHint({required this.onDone, super.key});

  /// Called at the end.
  final VoidCallback onDone;

  @override
  State<TwistHint> createState() => _TwistHintState();
}

class _TwistHintState extends State<TwistHint> with SingleTickerProviderStateMixin {
  late final AnimationController _time = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));

  @override
  void initState() {
    super.initState();
    _time.addStatusListener((status) {
      if (status.isCompleted) widget.onDone();
    });
    unawaited(_time.forward());
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: AnimatedBuilder(
        animation: _time,
        builder: (context, child) {
          final round = (_time.value * 2) % 1;
          // Fingers appear, turn, and disappear.
          final turn = Curves.easeInOut.transform(((round - 0.2) / 0.6).clamp(0, 1));
          final opacity = _time.isCompleted ? 0.0 : math.min(1, math.min(round, 1 - round) / 0.15).toDouble();
          final isStill = MediaQuery.disableAnimationsOf(context);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Opacity(
                opacity: isStill ? 1 : opacity,
                child: Transform.rotate(angle: isStill ? 0 : turn * math.pi / 2, child: const _Fingertips()),
              ),
              const SizedBox(height: 16),
              ?child,
            ],
          );
        },
        child: DecoratedBox(
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              AppLocalizations.of(context).twistHint,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Fingertips extends StatelessWidget {
  const _Fingertips();

  @override
  Widget build(BuildContext context) {
    final tip = DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white70,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black45, width: 2),
      ),
      child: const SizedBox.square(dimension: 40),
    );
    return SizedBox(
      width: 180,
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [tip, tip]),
    );
  }
}
