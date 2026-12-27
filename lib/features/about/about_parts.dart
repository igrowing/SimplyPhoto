import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simplyphoto/shared/open_elsewhere.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Opens a page in the browser. Returns `false` if there is none.
typedef OpenPage = Future<bool> Function(Uri page);

/// A heading between the parts.
class AboutHeading extends StatelessWidget {
  /// Shows [text].
  const AboutHeading(this.text, {super.key});

  /// What follows.
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    ),
  );
}

/// A text that leads somewhere.
class AboutLink extends StatelessWidget {
  /// Leads to another screen of the app.
  const AboutLink(this.text, {required this.onTap, super.key});

  /// What is there.
  final String text;

  /// Called for a tap, `null` for a mere text.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = onTap == null ? null : theme.colorScheme.primary;
    return Semantics(
      link: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          // Large enough for a finger.
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: color,
                decoration: onTap == null ? null : TextDecoration.underline,
                decorationColor: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A link that opens in the browser (ABO-4). While the app is pinned it leads nowhere (ABO-5).
class AboutPageLink extends StatelessWidget {
  /// Leads to [page].
  const AboutPageLink(this.text, {required this.page, required this.openPage, super.key});

  /// What is there.
  final String text;

  /// Where it leads.
  final Uri page;

  /// Opens it.
  final OpenPage openPage;

  @override
  Widget build(BuildContext context) => AboutLink(
    text,
    onTap: PinnedScope.of(context) ? null : () => unawaited(openElsewhere(context, () => openPage(page))),
  );
}

/// A page with texts that is closed with OK or Back (ABO-1).
class AboutPage extends StatelessWidget {
  /// Shows [children] below [title].
  const AboutPage({required this.title, required this.ok, required this.children, super.key});

  /// The heading of the page.
  final String title;

  /// Text of the button that closes it.
  final String ok;

  /// The parts of the page.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          // Longer lines are hard to read.
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Scrollbar(
                  child: SingleChildScrollView(
                    primary: true,
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.headlineSmall)),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(onPressed: () => Navigator.pop(context), child: Text(ok)),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
