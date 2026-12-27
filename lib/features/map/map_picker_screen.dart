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

/// What the map is used for.
enum _Use { point, area, view }

/// Lets the user choose a point or an area on a map, or shows a position (17.3).
///
/// Returns a [ChosenPoint] or a [PhotoArea], and `null` if the user gave up.
class MapPickerScreen extends StatefulWidget {
  /// Creates the picker for a point. It opens at [position] if that is given. The [edited] photos are marked.
  ///
  /// With [onReady] it is a part of another screen, which has the buttons. It gets a function that remembers the map and
  /// returns the point, `null` as long as there is none.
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
    this.zoom,
    this.edited = const [],
    this.onReady,
    this.isShown = true,
    super.key,
  }) : _use = _Use.point,
       name = null,
       area = null;

  /// Shows [position], such as that of a link of another app, with its [name] (MAP-27).
  const MapPickerScreen.view({
    required this.photos,
    required this.places,
    required this.location,
    required this.surface,
    required this.actions,
    required this.views,
    required this.store,
    required this.editFilter,
    required (double, double) this.position,
    this.zoom,
    this.name,
    super.key,
  }) : _use = _Use.view,
       area = null,
       edited = const [],
       onReady = null,
       isShown = true;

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
  }) : _use = _Use.area,
       position = null,
       zoom = null,
       name = null,
       edited = const [],
       onReady = null,
       isShown = true;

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

  final _Use _use;

  /// The position the photo has, or that is shown.
  final (double, double)? position;

  /// How near [position] is shown, `null` if that does not matter.
  final double? zoom;

  /// What is at [position], `null` if that is not known.
  final String? name;

  /// Gets the way to finish, if another screen has the buttons.
  final ValueChanged<Future<ChosenPoint?> Function()>? onReady;

  /// Whether the map is on the screen and at rest (COL-17).
  final bool isShown;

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
        zoom: widget.zoom ?? _positionZoom,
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
    widget.onReady?.call(_takePoint);
    if (widget._use == _Use.point) await _loadKnown(memory);
  }

  Future<ChosenPoint?> _takePoint() async {
    final (controller, point) = (_controller, _point);
    final camera = controller?.camera;
    if (controller == null || camera == null || point == null) return null;
    await widget.store.write(_memory.showing(camera, controller.filter));
    return (latitude: point.$1, longitude: point.$2, zoom: camera.zoom);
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
    if (camera == null) return;
    final Object? result;
    if (widget._use == _Use.area) {
      result = controller.visibleArea;
      await widget.store.write(_memory.showing(camera, controller.filter));
    } else {
      result = await _takePoint();
      if (result == null) return;
    }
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

  Widget _buildMap(PhotoMapController controller) {
    final point = _point;
    return PhotoMap(
      controller: controller,
      surface: widget.surface,
      actions: widget.actions,
      isShown: widget.isShown,
      markers: [
        for (final (latitude, longitude) in _known)
          if ((latitude, longitude) != point) MapMarker(latitude, longitude, isChosen: false),
        if (point != null) MapMarker(point.$1, point.$2, isChosen: true),
      ],
      // The exact position of a photo, not the middle of the pin (MAP-23).
      onPin: (pin) => widget._use == _Use.point ? _choose(pin.position) : unawaited(controller.zoomTo(pin)),
      onTap: widget._use == _Use.point ? (latitude, longitude) => _choose((latitude, longitude)) : null,
    );
  }

  /// What is chosen or shown, or what to do.
  Widget _buildState(BuildContext context, AppLocalizations texts) {
    final point = _point;
    if (widget._use == _Use.area) return Text(texts.chooseAreaHint);
    if (point == null) return Text(texts.choosePositionHint);
    final position = Text(formatPosition(point.$1, point.$2), textDirection: TextDirection.ltr);
    final name = widget.name;
    if (name == null) return position;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: Theme.of(context).textTheme.titleMedium, maxLines: 3, overflow: TextOverflow.ellipsis),
        position,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final controller = _controller;
    final isPart = widget.onReady != null;
    final body = controller == null
        ? const SizedBox.expand()
        : Column(
            children: [
              Expanded(
                child: MediaQuery.removePadding(context: context, removeBottom: true, child: _buildMap(controller)),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(child: _buildState(context, texts)),
                      if (!isPart && widget._use != _Use.view) ...[
                        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: widget._use == _Use.area || _point != null
                              ? () => unawaited(_finish(controller))
                              : null,
                          child: Text(texts.ok),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
    if (isPart) return body;
    return Scaffold(
      // The keyboard covers a part of the map instead of moving it.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(switch (widget._use) {
          _Use.area => texts.chooseArea,
          _Use.point => texts.choosePosition,
          _Use.view => texts.tabMap,
        }),
        actions: [
          if (controller != null)
            IconButton(
              icon: const Icon(Icons.more_vert),
              tooltip: texts.more,
              onPressed: () => unawaited(_openMenu(controller)),
            ),
        ],
      ),
      body: body,
    );
  }

  void _choose((double, double) point) => setState(() => _point = point);
}
