import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/map/map_controller.dart';
import 'package:simplyphoto/features/map/photo_map.dart';
import 'package:simplyphoto/features/map/pin_layer.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/map_memory_store.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/photo_views.dart';

/// A place the user chose (MAP-23).
typedef ChosenPoint = ({double latitude, double longitude, double zoom});

/// Lets the user choose a point or an area on a map (17.3).
///
/// Returns a [ChosenPoint] or a [PhotoArea], and `null` if the user gave up.
class MapPickerScreen extends StatefulWidget {
  /// Creates the picker for a point. It opens at [position] if that is given. The [edited] photos are marked.
  const MapPickerScreen.point({
    required this.photos,
    required this.places,
    required this.location,
    required this.surface,
    required this.actions,
    required this.views,
    required this.store,
    required this.editFilter,
    this.position,
    this.edited = const [],
    super.key,
  }) : isArea = false,
       area = null;

  /// Creates the picker for an area. It opens at [area] if that is given.
  const MapPickerScreen.area({
    required this.photos,
    required this.places,
    required this.location,
    required this.surface,
    required this.actions,
    required this.views,
    required this.store,
    required this.editFilter,
    this.area,
    super.key,
  }) : isArea = true,
       position = null,
       edited = const [];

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

  /// Opens the photos in view.
  final PhotoViews views;

  /// What was chosen last.
  final MapMemoryStore store;

  /// Lets the user change the filter of the pins. Returns `null` if the user went back (MAP-26).
  final Future<PhotoFilter?> Function(BuildContext context, PhotoFilter filter) editFilter;

  /// Whether an area is chosen instead of a point.
  final bool isArea;

  /// The position the photo has.
  final (double, double)? position;

  /// The area used until now.
  final PhotoArea? area;

  /// The photos whose position is chosen (EDT-9).
  final List<PhotoId> edited;

  @override
  State<MapPickerScreen> createState() => _MapPickerScreenState();
}

class _MapPickerScreenState extends State<MapPickerScreen> {
  static final _log = Logger('MapPickerScreen');

  /// Zoom for a position without a remembered one.
  static const _positionZoom = 14.0;

  PhotoMapController? _controller;
  MapMemory _memory = const MapMemory();
  late (double, double)? _point = widget.position;
  Set<(double, double)> _known = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final memory = await widget.store.read();
    if (!mounted) return;
    final size = MediaQuery.sizeOf(context);
    final camera = switch ((widget.position, widget.area)) {
      ((final latitude, final longitude), _) => MapCamera(
        latitude: latitude,
        longitude: longitude,
        zoom: _positionZoom,
      ),
      (_, final area?) when !area.isEmpty => _cameraFor(area, size),
      _ => memory.camera ?? _cameraFor(europe, size),
    };
    setState(() {
      _memory = memory;
      _controller = PhotoMapController(
        photos: widget.photos,
        places: widget.places,
        location: widget.location,
        source: FilteredPhotos(memory.filter),
        start: camera,
      );
    });
    if (!widget.isArea) await _loadKnown(memory);
  }

  static MapCamera _cameraFor(PhotoArea area, Size size) =>
      // The bars above and below the map take about this much.
      MapCamera.showing(area, width: size.width, height: size.height - 240);

  /// Marks the edited photos and the positions used last (EDT-9).
  Future<void> _loadKnown(MapMemory memory) async {
    var edited = PhotoPositions.empty();
    try {
      edited = await widget.photos.positions(ChosenPhotos.of(widget.edited));
    } on Exception catch (e, s) {
      _log.warning('The positions of the edited photos could not be read', e, s);
    }
    if (!mounted) return;
    setState(() {
      _known = {
        for (var i = 0; i < edited.length; i++) (edited.latitudes[i], edited.longitudes[i]),
        ...memory.positions,
      };
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _finish(PhotoMapController controller) async {
    final camera = controller.camera;
    final point = _point;
    if (camera == null) return;
    final Object? result;
    final memory = _memory.showing(camera, controller.filter);
    if (widget.isArea) {
      result = controller.visibleArea;
    } else if (point != null) {
      result = (latitude: point.$1, longitude: point.$2, zoom: camera.zoom);
    } else {
      return;
    }
    await widget.store.write(memory);
    if (mounted) Navigator.pop(context, result);
  }

  Future<void> _editFilter(PhotoMapController controller) async {
    final filter = await widget.editFilter(context, controller.filter);
    if (filter != null && mounted) await controller.show(FilteredPhotos(filter));
  }

  /// The photos in the visible area that fit the filter, as numbers: the filter may have an area already.
  void _openVisible(PhotoMapController controller, PhotoScreen view) {
    final ids = controller.visibleIds;
    unawaited(widget.views.open(context, view, ChosenPhotos(ids), title: AppLocalizations.of(context).photosInView));
  }

  Future<void> _openMenu(PhotoMapController controller) async {
    final texts = AppLocalizations.of(context);
    final count = controller.visibleIds.length;
    Widget item(IconData icon, String title, VoidCallback? action, {int? count}) => Builder(
      builder: (context) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: count == null ? null : Text('$count'),
        enabled: action != null,
        onTap: () => Navigator.pop(context, action),
      ),
    );
    VoidCallback? show(PhotoScreen view) => count == 0 ? null : () => _openVisible(controller, view);

    final chosen = await showMenuSheet<VoidCallback>(
      context,
      children: [
        item(Icons.filter_alt_outlined, texts.filter, () => unawaited(_editFilter(controller))),
        item(Icons.grid_view, texts.showVisibleInGallery, show(PhotoScreen.gallery), count: count),
        item(Icons.fullscreen, texts.showVisibleInViewer, show(PhotoScreen.viewer), count: count),
      ],
    );
    if (mounted) chosen?.call();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final controller = _controller;
    final point = _point;
    return Scaffold(
      // The keyboard covers a part of the map instead of moving it.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(widget.isArea ? texts.chooseArea : texts.choosePosition),
        actions: [
          if (controller != null)
            IconButton(
              icon: const Icon(Icons.more_vert),
              tooltip: texts.more,
              onPressed: () => unawaited(_openMenu(controller)),
            ),
        ],
      ),
      body: controller == null
          ? const SizedBox.expand()
          : Column(
              children: [
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeBottom: true,
                    child: PhotoMap(
                      controller: controller,
                      surface: widget.surface,
                      actions: widget.actions,
                      markers: [
                        for (final (latitude, longitude) in _known)
                          if ((latitude, longitude) != point) MapMarker(latitude, longitude, isChosen: false),
                        if (point != null) MapMarker(point.$1, point.$2, isChosen: true),
                      ],
                      // The exact position of a photo, not the middle of the pin (MAP-23).
                      onPin: (pin) => widget.isArea ? unawaited(controller.zoomTo(pin)) : _choose(pin.position),
                      onTap: widget.isArea ? null : (latitude, longitude) => _choose((latitude, longitude)),
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.isArea
                                ? texts.chooseAreaHint
                                : point == null
                                ? texts.choosePositionHint
                                : formatPosition(point.$1, point.$2),
                            textDirection: point == null ? null : TextDirection.ltr,
                          ),
                        ),
                        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: widget.isArea || point != null ? () => unawaited(_finish(controller)) : null,
                          child: Text(texts.ok),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  void _choose((double, double) point) => setState(() => _point = point);
}
