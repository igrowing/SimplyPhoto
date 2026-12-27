import 'package:flutter/material.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// Says how many photos are selected, at the top of a gallery (TAB-6).
class SelectionLine extends StatelessWidget {
  /// Creates the line.
  const SelectionLine({required this.count, required this.onCancel, super.key});

  /// Number of selected photos.
  final int count;

  /// Ends selecting.
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return SizedBox(
      // As high as the tabs, so that the photos stay where they are.
      height: kTextTabBarHeight,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(texts.selectedCount(count), style: Theme.of(context).textTheme.titleMedium),
              ),
            ),
            TextButton(onPressed: onCancel, child: Text(texts.cancel)),
          ],
        ),
      ),
    );
  }
}
