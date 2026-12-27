import 'package:flutter/material.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Says why there are no photos, with a way out. Without one while the app is pinned (PIN-3).
class MessageView extends StatelessWidget {
  /// Creates the view. [action] and [onAction] come together, and so do [other] and [onOther].
  const MessageView({
    required this.icon,
    required this.text,
    this.action,
    this.onAction,
    this.other,
    this.onOther,
    super.key,
  });

  /// Picture above the text.
  final IconData icon;

  /// What happened.
  final String text;

  /// Label of the button.
  final String? action;

  /// Called when the button is tapped.
  final VoidCallback? onAction;

  /// Label of a second button.
  final String? other;

  /// Called when the second button is tapped.
  final VoidCallback? onOther;

  @override
  Widget build(BuildContext context) {
    final (action, other) = PinnedScope.of(context) ? (null, null) : (this.action, this.other);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            if (action != null) ...[const SizedBox(height: 16), FilledButton(onPressed: onAction, child: Text(action))],
            if (other != null) ...[const SizedBox(height: 8), TextButton(onPressed: onOther, child: Text(other))],
          ],
        ),
      ),
    );
  }
}
