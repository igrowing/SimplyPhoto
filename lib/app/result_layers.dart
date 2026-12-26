import 'package:flutter/material.dart';
import 'package:simplyphoto/app/tab_results.dart';

/// Shows the top result above the content of a tab. What is below it stays as it was left.
class ResultLayers extends StatelessWidget {
  /// Shows [results] above [child].
  const ResultLayers({required this.results, required this.builder, required this.child, super.key});

  /// The results, the one on top last.
  final List<TabResult> results;

  /// Builds a result.
  final Widget Function(TabResult result) builder;

  /// The content of the tab.
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Visibility(key: const ValueKey('content'), visible: results.isEmpty, maintainState: true, child: child),
      for (final result in results)
        Visibility(
          key: ObjectKey(result),
          visible: result == results.last,
          maintainState: true,
          child: builder(result),
        ),
    ],
  );
}
