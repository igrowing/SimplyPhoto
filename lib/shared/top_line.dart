import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The line at the top of a screen without an app bar. As high as the tabs whose place it takes, so that what is below
/// stays where it is.
class _TopLine extends StatelessWidget {
  const _TopLine({required this.button, required this.text, this.end});

  final Widget button;
  final Widget text;
  final Widget? end;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: kTextTabBarHeight),
    child: Padding(
      padding: const EdgeInsetsDirectional.only(end: 4),
      child: Row(
        children: [
          button,
          Expanded(child: text),
          ?end,
        ],
      ),
    ),
  );
}

TextStyle _styleOf(BuildContext context) => Theme.of(context).textTheme.titleMedium ?? const TextStyle();

/// Says how many photos or albums are selected (TAB-6, COL-24).
class SelectionLine extends StatelessWidget {
  /// Creates the line.
  const SelectionLine({required this.count, required this.onCancel, super.key});

  /// Number of selected things.
  final int count;

  /// Ends selecting.
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return _TopLine(
      button: IconButton(tooltip: texts.endSelection, onPressed: onCancel, icon: const Icon(Icons.close)),
      text: Semantics(liveRegion: true, child: Text(texts.selectedCount(count), style: _styleOf(context))),
    );
  }
}

/// Photos or albums below a [HeadingLine]. Notifies when their number changes.
abstract interface class HeadedContent implements Listenable {
  /// How many there are, `null` until it is known.
  int? get shownCount;

  /// Whether the first ones are out of view.
  ValueListenable<bool> get isScrolled;

  /// Goes back to the first ones.
  void showBeginning();
}

/// Name and number of what is open, with the way back and the way to its beginning (GAL-37).
class HeadingLine extends StatelessWidget {
  /// Creates the line.
  const HeadingLine({required this.name, required this.content, required this.onBack, super.key});

  /// Name of what is shown.
  final String name;

  /// What is shown.
  final HeadedContent content;

  /// Leaves what is shown.
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final numbers = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag());
    return _TopLine(
      button: IconButton(tooltip: texts.back, onPressed: onBack, icon: const Icon(Icons.arrow_back)),
      text: Semantics(
        header: true,
        child: ListenableBuilder(
          listenable: content,
          builder: (context, _) => switch (content.shownCount) {
            final count? => _HeadingText(name: name, number: numbers.format(count), style: _styleOf(context)),
            null => Text(name, style: _styleOf(context), maxLines: 1, overflow: TextOverflow.ellipsis),
          },
        ),
      ),
      end: ValueListenableBuilder(
        valueListenable: content.isScrolled,
        builder: (context, isScrolled, _) => isScrolled
            ? IconButton(
                tooltip: texts.toBeginning,
                onPressed: content.showBeginning,
                icon: const Icon(Icons.arrow_upward),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// Name and number of what is shown. A long name is shortened, the number never.
class _HeadingText extends StatelessWidget {
  const _HeadingText({required this.name, required this.number, required this.style});

  final String name;
  final String number;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final whole = AppLocalizations.of(context).albumHeading(name, number);
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: whole, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final isLong = painter.didExceedMaxLines;
        painter.dispose();
        if (!isLong) return Text(whole, style: style, maxLines: 1);
        return Row(
          children: [
            Flexible(
              child: Text(name, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Text(' ($number)', style: style, maxLines: 1),
          ],
        );
      },
    );
  }
}
