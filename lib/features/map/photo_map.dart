import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/map/map_controller.dart';
import 'package:simplyphoto/features/map/map_credit.dart';
import 'package:simplyphoto/features/map/pin_layer.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/filter_text.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// A map with photos: the search field for a place, below it the conditions, and below them the map (17).
class PhotoMap extends StatefulWidget {
  /// Creates the map of [controller].
  const PhotoMap({
    required this.controller,
    required this.surface,
    required this.actions,
    required this.onPin,
    this.onPinLongPress,
    this.onTap,
    this.markers = const [],
    this.isShown = true,
    this.onBack,
    super.key,
  });

  /// State of the map.
  final PhotoMapController controller;

  /// Draws the map images.
  final MapSurface surface;

  /// Opens the pages of the credit.
  final PhotoActions actions;

  /// Called for a tap on a pin.
  final ValueChanged<PhotoPin> onPin;

  /// Called for a long press on a pin.
  final ValueChanged<PhotoPin>? onPinLongPress;

  /// Called with the latitude and longitude of a tap on the map or a marker.
  final void Function(double latitude, double longitude)? onTap;

  /// Places that are no photos.
  final List<MapMarker> markers;

  /// Whether the map is on the screen and at rest. Before that nothing is loaded (COL-17).
  final bool isShown;

  /// Leaves the map, with an arrow before the search field (MAP-31). `null` for no arrow.
  final VoidCallback? onBack;

  @override
  State<PhotoMap> createState() => _PhotoMapState();
}

class _PhotoMapState extends State<PhotoMap> {
  static final _log = Logger('PhotoMap');

  final _text = TextEditingController();
  final _focus = FocusNode();
  late final AppLifecycleListener _lifecycle;

  /// Whether the phone can draw the map, `null` until it is known.
  bool? _isSupported;
  bool _wasShown = false;
  bool _isAppShown = true;
  bool _isCovered = false;
  LocationState? _told;

  PhotoMapController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) unawaited(_controller.prepareSearch());
    });
    _controller.addListener(_tellLocation);
    _lifecycle = AppLifecycleListener(
      onHide: () => _setAppShown(isShown: false),
      onShow: () => _setAppShown(isShown: true),
    );
    unawaited(_controller.load());
    unawaited(_checkSupport());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another screen lies above the map.
    _isCovered = !TickerMode.valuesOf(context).enabled;
    _followVisibility();
  }

  @override
  void didUpdateWidget(PhotoMap old) {
    super.didUpdateWidget(old);
    _followVisibility();
  }

  @override
  void dispose() {
    _controller.removeListener(_tellLocation);
    _controller.setVisible(isVisible: false);
    _lifecycle.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _checkSupport() async {
    var isSupported = false;
    try {
      isSupported = await widget.surface.isSupported();
    } on PlatformException catch (e, s) {
      _log.severe('It is not known whether the phone can draw the map', e, s);
    }
    if (mounted) setState(() => _isSupported = isSupported);
  }

  bool get _isVisible => widget.isShown && _isAppShown && !_isCovered;

  void _setAppShown({required bool isShown}) {
    setState(() => _isAppShown = isShown);
    _followVisibility();
  }

  void _followVisibility() {
    if (widget.isShown) {
      _wasShown = true;
    } else {
      // The tab stays alive. With the focus, its keyboard would come up over another tab (MAP-13).
      _focus.unfocus();
    }
    _controller.setVisible(isVisible: _isVisible);
  }

  /// Says why there is no position (MAP-19).
  void _tellLocation() {
    final state = _controller.location;
    if (state.runtimeType == _told.runtimeType) return;
    _told = state;
    if (state == null) return;
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    messenger.hideCurrentSnackBar();
    final message = switch (state) {
      LocationSearching() => texts.locationSearching,
      LocationRefused() => texts.locationRefused,
      LocationOff() => texts.locationOff,
      LocationFound() => null,
    };
    if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _submit(String text) async {
    final hit = await _controller.searchFirst(text);
    if (hit != null && mounted) _text.text = hit.names.parts.join(', ');
  }

  void _choose(PlaceHit hit) {
    _text.text = hit.names.parts.join(', ');
    _focus.unfocus();
    _controller.choose(hit);
  }

  Widget _buildSearch(AppLocalizations texts) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
    child: ListenableBuilder(
      listenable: _text,
      builder: (context, _) => TextField(
        controller: _text,
        focusNode: _focus,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        onChanged: (text) => unawaited(_controller.suggest(text)),
        onSubmitted: (text) => unawaited(_submit(text)),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(28)),
            borderSide: BorderSide.none,
          ),
          prefixIcon: const Icon(Icons.search),
          hintText: texts.searchPlace,
          suffixIcon: _text.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear),
                  tooltip: texts.clear,
                  onPressed: () {
                    _text.clear();
                    _controller.endSearch();
                  },
                ),
        ),
      ),
    ),
  );

  static IconData _iconOf(ConditionKind kind) => switch (kind) {
    ConditionKind.favourites => Icons.star_outline_rounded,
    ConditionKind.text => Icons.search,
    ConditionKind.folder => Icons.folder_outlined,
    ConditionKind.album => Icons.photo_album_outlined,
    ConditionKind.tag => Icons.sell_outlined,
    ConditionKind.date => Icons.calendar_month_outlined,
    ConditionKind.area => Icons.crop_free,
    ConditionKind.other => Icons.filter_alt_outlined,
  };

  Widget _buildLabel(MapLabel label, AppLocalizations texts) {
    final name = describeFilter(label.condition.only, texts);
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: Semantics(
        label: label.isRemoved ? texts.undoCondition(name) : texts.removeThisCondition(name),
        button: true,
        excludeSemantics: true,
        onTap: () => _controller.tapLabel(label),
        child: ActionChip(
          avatar: Icon(label.isRemoved ? Icons.undo : _iconOf(label.condition.kind)),
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(label.isRemoved ? texts.undo : name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          onPressed: () => _controller.tapLabel(label),
        ),
      ),
    );
  }

  Widget _buildMessage(String text, {IconData? icon}) => Card(
    margin: const EdgeInsets.all(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Icon(icon)),
          Flexible(child: Semantics(liveRegion: true, child: Text(text))),
        ],
      ),
    ),
  );

  /// The topmost line: the search field, and before it the way back where other screens have it too (GAL-37).
  Widget _buildTopLine(AppLocalizations texts) {
    final search = _buildSearch(texts);
    final onBack = widget.onBack;
    if (onBack == null) return search;
    return Row(
      children: [
        IconButton(tooltip: texts.back, onPressed: onBack, icon: const Icon(Icons.arrow_back)),
        Expanded(child: search),
      ],
    );
  }

  Widget _buildHits(AppLocalizations texts) => Card(
    margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
    clipBehavior: Clip.antiAlias,
    child: ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        for (final hit in _controller.hits)
          ListTile(
            dense: true,
            leading: const Icon(Icons.place_outlined),
            title: Text(hit.names.parts.first),
            subtitle: hit.names.parts.length < 2 ? null : Text(hit.names.parts.skip(1).join(', ')),
            onTap: () => _choose(hit),
          ),
      ],
    ),
  );

  Widget _buildMap(MapCamera camera) => Listener(
    // The first touch of the map ends typing.
    onPointerDown: (_) {
      _focus.unfocus();
      _controller.endSearch();
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.surface.build(
          MapSurfaceView(
            start: camera,
            isDark: Theme.of(context).brightness == Brightness.dark,
            isPaused: !_isVisible,
            onReady: _controller.attach,
            onCamera: _controller.follow,
            onLoaded: _controller.onLoaded,
            onImage: _controller.onImage,
            onFailed: _controller.onFailed,
            onTap: (latitude, longitude) => widget.onTap?.call(latitude, longitude),
          ),
        ),
        PinLayer(
          controller: _controller,
          camera: camera,
          markers: widget.markers,
          onPin: widget.onPin,
          onPinLongPress: widget.onPinLongPress ?? widget.onPin,
          onMarker: (marker) => widget.onTap?.call(marker.latitude, marker.longitude),
        ),
      ],
    ),
  );

  Widget _buildLowerEdge(AppLocalizations texts) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              heightFactor: 1,
              child: MapCredit(actions: widget.actions),
            ),
          ),
          const SizedBox(width: 16),
          Padding(
            padding: const EdgeInsets.all(8),
            child: FloatingActionButton(
              heroTag: null,
              tooltip: texts.myLocation,
              onPressed: _controller.goToUser,
              child: Icon(_controller.location is LocationFound ? Icons.my_location : Icons.location_searching),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildContent(BoxConstraints box, AppLocalizations texts) {
    if (_isSupported == false) return MessageView(icon: Icons.map_outlined, text: texts.mapUnsupported);
    final camera = _controller.layOut(box.biggest);
    if (_controller.hasFailed && camera == null) {
      return MessageView(icon: Icons.error_outline, text: texts.photosFailed);
    }
    final isReady = (_isSupported ?? false) && _wasShown && camera != null;
    final hits = _controller.hits;
    // The keyboard lies over the map, and must not cover the suggestions.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Stack(
      children: [
        Positioned.fill(
          child: isReady ? _buildMap(camera) : ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest),
        ),
        Positioned(left: 0, right: 0, bottom: 0, child: _buildLowerEdge(texts)),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: (box.maxHeight - keyboard).clamp(64, double.infinity)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hits.isNotEmpty)
                  Flexible(child: _buildHits(texts))
                else if (_controller.notFound case final name?)
                  _buildMessage(texts.placeNotFound(name))
                else ...[
                  if (_controller.positions?.isEmpty ?? false) _buildMessage(texts.noPhotosOnMap),
                  if (_controller.isOffline) _buildMessage(texts.mapOffline, icon: Icons.cloud_off_outlined),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final labels = _controller.labels;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTopLine(texts),
            if (labels.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [for (final label in labels) _buildLabel(label, texts)]),
              ),
            Expanded(child: LayoutBuilder(builder: (context, box) => _buildContent(box, texts))),
          ],
        );
      },
    );
  }
}
