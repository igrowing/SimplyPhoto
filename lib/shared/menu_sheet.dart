import 'package:flutter/material.dart';

/// Shows a list of choices from the lower edge: a menu, or a tool's options.
///
/// [route] may allow it while the app is pinned.
Future<T?> showMenuSheet<T>(
  BuildContext context, {
  required List<Widget> children,
  String? title,
  RouteSettings? route,
}) => showModalBottomSheet<T>(
  context: context,
  routeSettings: route,
  showDragHandle: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 480),
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
              child: Text(title, style: Theme.of(context).textTheme.titleMedium),
            ),
          ...children,
        ],
      ),
    ),
  ),
);

/// A line of [showMenuSheet] that closes it with a value. Greyed out unless it [isEnabled].
class MenuChoice<T extends Object> extends StatelessWidget {
  /// Creates the line.
  const MenuChoice({required this.icon, required this.text, required this.value, this.isEnabled = true, super.key});

  /// Picture before the text.
  final IconData icon;

  /// What it does.
  final String text;

  /// What the sheet returns. `null` if nothing is to be done.
  final T? value;

  /// Whether it can be chosen.
  final bool isEnabled;

  @override
  Widget build(BuildContext context) =>
      ListTile(leading: Icon(icon), title: Text(text), enabled: isEnabled, onTap: () => Navigator.pop(context, value));
}
