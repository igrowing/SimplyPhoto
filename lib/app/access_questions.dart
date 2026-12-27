import 'package:flutter/material.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// Tells why access to all files is needed. Returns whether the user agrees (PRM-1).
Future<bool> explainAllFiles(BuildContext context) async {
  final texts = AppLocalizations.of(context);
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(texts.allFilesTitle),
      content: SingleChildScrollView(child: Text(texts.allFilesText)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.notNow)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.openSettings)),
      ],
    ),
  );
  return agreed ?? false;
}

/// Shown instead of photos while the app may not see any (PRM-1).
class NoAccessView extends StatelessWidget {
  /// Creates the message. Its button calls [onAsk].
  const NoAccessView({required this.onAsk, super.key});

  /// Asks for access.
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return MessageView(icon: Icons.lock_outline, text: texts.noAccess, action: texts.allowAccess, onAction: onAsk);
  }
}
