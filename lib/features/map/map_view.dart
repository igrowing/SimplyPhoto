import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/map/map_controller.dart';
import 'package:simplyphoto/features/map/photo_map.dart';
import 'package:simplyphoto/features/map/pin_menu.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/photo_views.dart';

/// The photo map: the content of the Map tab, and of the screen opened with "Show in map" (17.2).
class MapView extends StatefulWidget {
  /// Creates the map with the photos of [source].
  const MapView({
    required this.photos,
    required this.places,
    required this.location,
    required this.surface,
    required this.actions,
    required this.views,
    required this.source,
    this.isShown = true,
    this.onBack,
    super.key,
  });

  /// The library.
  final PhotoRepository photos;

  /// The place list.
  final PlaceFinder places;

  /// Finds the user.
  final LocationService location;

  /// Draws the map images.
  final MapSurface surface;

  /// Opens other apps.
  final PhotoActions actions;

  /// Opens the photos of a pin.
  final PhotoViews views;

  /// Which photos. Later values have no effect.
  final PhotoSource source;

  /// Whether the map is on the screen and at rest (COL-17).
  final bool isShown;

  /// Leaves the map. `null` if it is a tab, which has nothing to go back to.
  final VoidCallback? onBack;

  @override
  State<MapView> createState() => _MapViewState();
}

class _MapViewState extends State<MapView> {
  late final _controller = PhotoMapController(
    photos: widget.photos,
    places: widget.places,
    location: widget.location,
    source: widget.source,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhotoMap(
    controller: _controller,
    surface: widget.surface,
    onBack: widget.onBack,
    actions: widget.actions,
    isShown: widget.isShown,
    // A gallery with exactly these photos (MAP-10).
    onPin: (pin) => unawaited(
      widget.views.open(
        context,
        PhotoScreen.gallery,
        ChosenPhotos(pin.ids),
        title: AppLocalizations.of(context).photosOnMap,
      ),
    ),
    onPinLongPress: (pin) => unawaited(
      showPinMenu(
        context,
        pin,
        controller: _controller,
        photos: widget.photos,
        actions: widget.actions,
        views: widget.views,
      ),
    ),
  );
}
