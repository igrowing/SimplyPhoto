import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';

final _log = Logger('MapCredit');

/// Hands something to another app, and tells the user if there is none.
Future<void> openElsewhere(BuildContext context, Future<bool> Function() open) async {
  final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
  var isOpen = false;
  try {
    isOpen = await open();
  } on PlatformException catch (e, s) {
    _log.warning('Another app could not be opened', e, s);
  }
  if (!isOpen) messenger.showSnackBar(SnackBar(content: Text(texts.noAppForThis)));
}

/// Says whose map it is, and leads to the licenses (MAP-2).
class MapCredit extends StatelessWidget {
  /// Creates the credit.
  const MapCredit({required this.actions, super.key});

  /// Opens the pages.
  final PhotoActions actions;

  Future<void> _openLinks(BuildContext context) async {
    final texts = AppLocalizations.of(context);
    final page = await showMenuSheet<Uri>(
      context,
      children: [
        for (final (name, host, path) in [
          (texts.creditImages, 'openfreemap.org', ''),
          (texts.creditDesign, 'openmaptiles.org', ''),
          (texts.creditData, 'www.openstreetmap.org', '/copyright'),
        ])
          Builder(
            builder: (context) => ListTile(
              leading: const Icon(Icons.open_in_new),
              title: Text(name),
              onTap: () => Navigator.pop(context, Uri.https(host, path)),
            ),
          ),
      ],
    );
    if (page != null && context.mounted) await openElsewhere(context, () => actions.openPage(page));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      link: true,
      child: Material(
        color: theme.colorScheme.surface.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(4),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(_openLinks(context)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text(AppLocalizations.of(context).mapCredit, style: theme.textTheme.labelSmall),
          ),
        ),
      ),
    );
  }
}
