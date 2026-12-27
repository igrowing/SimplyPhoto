import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/map/map_controller.dart';
import 'package:simplyphoto/features/map/map_credit.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/newest_photo.dart';
import 'package:simplyphoto/shared/photo_views.dart';

/// Shows a photo of [pin] and what can be done with its photos (MAP-11).
Future<void> showPinMenu(
  BuildContext context,
  PhotoPin pin, {
  required PhotoMapController controller,
  required PhotoRepository photos,
  required PhotoActions actions,
  required PhotoViews views,
}) async {
  final texts = AppLocalizations.of(context);
  final source = ChosenPhotos(pin.ids);
  Widget item(IconData icon, String title, VoidCallback action, {int? count}) => Builder(
    builder: (context) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: count == null ? null : Text('$count'),
      onTap: () => Navigator.pop(context, action),
    ),
  );

  VoidCallback show(PhotoScreen view) =>
      () => unawaited(views.open(context, view, source, title: texts.photosOnMap));

  final (latitude, longitude) = pin.position;
  final chosen = await showMenuSheet<VoidCallback>(
    context,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
        child: Row(
          children: [
            NewestPhoto(photos: photos, source: source, side: 96),
            const SizedBox(width: 16),
            Expanded(child: Text(texts.photoCount(pin.count), style: Theme.of(context).textTheme.titleMedium)),
          ],
        ),
      ),
      item(Icons.zoom_in, texts.zoomToPhotos, () => unawaited(controller.zoomTo(pin))),
      item(
        Icons.open_in_new,
        texts.openInMapApp,
        () => unawaited(openElsewhere(context, () => actions.openInMapApp(latitude, longitude))),
      ),
      item(Icons.grid_view, texts.viewGallery, show(PhotoScreen.gallery), count: pin.count),
      item(Icons.fullscreen, texts.viewViewer, show(PhotoScreen.viewer), count: pin.count),
      item(Icons.map_outlined, texts.tabMap, show(PhotoScreen.map), count: pin.count),
    ],
  );
  if (chosen != null && context.mounted) chosen();
}
