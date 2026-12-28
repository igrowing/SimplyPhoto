import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

String _fieldName(AlbumField field, AppLocalizations texts) => switch (field) {
  AlbumField.date => texts.sortDate,
  AlbumField.name => texts.sortName,
  AlbumField.number => texts.sortNumber,
  AlbumField.size => texts.sortSize,
};

/// Lets the user choose the order of albums (COL-19). The current one is reversed by choosing it again.
Future<AlbumField?> askAlbumOrder(BuildContext context, AlbumOrder order) {
  final texts = AppLocalizations.of(context);
  return showMenuSheet<AlbumField>(
    context,
    title: texts.sortAlbumsTitle,
    route: staysWhilePinned,
    children: [
      for (final field in AlbumField.values)
        ListTile(
          title: Text(_fieldName(field, texts)),
          selected: field == order.field,
          trailing: field == order.field ? Icon(order.descending ? Icons.arrow_downward : Icons.arrow_upward) : null,
          onTap: () => Navigator.pop(context, field),
        ),
    ],
  );
}

/// The toolbar's button that shows [order], as that of a gallery does (GAL-28).
ToolbarButton albumOrderButton(AlbumOrder order, AppLocalizations texts, {required VoidCallback onPressed}) {
  final name = _fieldName(order.field, texts);
  return ToolbarButton(
    icon: order.descending ? Icons.south : Icons.north,
    label: name,
    description: order.descending ? texts.sortedDescending(name) : texts.sortedAscending(name),
    onPressed: onPressed,
  );
}
