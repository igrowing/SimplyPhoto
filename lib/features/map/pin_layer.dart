import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/map/map_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/location_service.dart';

/// A place on the map that is no pin of photos.
@immutable
class MapMarker {
  /// Creates it.
  const MapMarker(this.latitude, this.longitude, {required this.isChosen});

  /// Degrees.
  final double latitude;

  /// Degrees.
  final double longitude;

  /// Whether it is the position chosen now. Otherwise it is one the user may choose (EDT-9).
  final bool isChosen;
}

/// The pins and markers over the map. Everything but a tap on them goes to the map below.
class PinLayer extends StatelessWidget {
  /// Creates the layer for [controller].
  const PinLayer({
    required this.controller,
    required this.camera,
    required this.markers,
    required this.onPin,
    required this.onPinLongPress,
    required this.onMarker,
    super.key,
  });

  /// State of the map.
  final PhotoMapController controller;

  /// What the map shows.
  final MapCamera camera;

  /// Other places.
  final List<MapMarker> markers;

  /// Called for a tap on a pin.
  final ValueChanged<PhotoPin> onPin;

  /// Called for a long press on a pin.
  final ValueChanged<PhotoPin> onPinLongPress;

  /// Called for a tap on a marker.
  final ValueChanged<MapMarker> onMarker;

  static const _dot = 22.0;
  static const _drop = 48.0;

  Widget _place(double x, double y, {required double side, required Widget child, bool isDrop = false}) {
    final size = controller.size;
    final (left, top) = camera.toScreen(x, y, width: size.width, height: size.height);
    return Positioned(
      key: child.key,
      left: left - side / 2,
      // The tip of a drop is on the place.
      top: isDrop ? top - side : top - side / 2,
      width: side,
      height: side,
      child: child,
    );
  }

  Widget _placeAt(
    double latitude,
    double longitude, {
    required double side,
    required Widget child,
    bool isDrop = false,
  }) => _place(mapX(longitude), mapY(latitude), side: side, isDrop: isDrop, child: child);

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        for (final pin in controller.pins)
          _place(
            pin.x,
            pin.y,
            side: pinSize,
            child: _TapTarget(
              label: texts.pinPhotos(pin.count),
              onTap: () => onPin(pin),
              onLongPress: () => onPinLongPress(pin),
              child: _PinCircle(count: pin.count),
            ),
          ),
        for (final marker in markers)
          if (!marker.isChosen)
            _placeAt(
              marker.latitude,
              marker.longitude,
              side: pinSize,
              child: _TapTarget(
                label: texts.usedPosition,
                onTap: () => onMarker(marker),
                child: Center(
                  child: _Dot(side: _dot, color: colors.tertiary),
                ),
              ),
            ),
        if (controller.location case LocationFound(:final latitude, :final longitude))
          _placeAt(
            latitude,
            longitude,
            side: _dot,
            child: IgnorePointer(
              child: Semantics(
                label: texts.myLocation,
                child: const _Dot(side: _dot, color: Color(0xFF1A73E8)),
              ),
            ),
          ),
        for (final marker in markers)
          if (marker.isChosen)
            _placeAt(
              marker.latitude,
              marker.longitude,
              side: _drop,
              isDrop: true,
              child: IgnorePointer(
                child: Icon(
                  Icons.location_on,
                  size: _drop,
                  color: colors.tertiary,
                  semanticLabel: texts.chosenPosition,
                ),
              ),
            ),
      ],
    );
  }
}

class _PinCircle extends StatelessWidget {
  const _PinCircle({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final ThemeData(colorScheme: colors, :textTheme) = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(3),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.primary,
          shape: BoxShape.circle,
          border: Border.all(color: colors.surface, width: 2),
          boxShadow: kElevationToShadow[2],
        ),
        child: Padding(
          padding: const EdgeInsets.all(5),
          // Larger letters of the system must stay inside.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(pinLabel(count), style: textTheme.titleSmall?.copyWith(color: colors.onPrimary)),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.side, required this.color});

  final double side;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: side,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(context).colorScheme.surface, width: 3),
        boxShadow: kElevationToShadow[2],
      ),
    ),
  );
}

class _TapTarget extends StatelessWidget {
  const _TapTarget({required this.label, required this.onTap, required this.child, this.onLongPress});

  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => _SharedTouch(
    child: Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTap: onTap,
        onLongPress: onLongPress,
        child: child,
      ),
    ),
  );
}

/// Lets the widgets below take part in each touch, so that a movement begun on a pin moves the map.
class _SharedTouch extends SingleChildRenderObjectWidget {
  const _SharedTouch({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSharedTouch();
}

class _RenderSharedTouch extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    super.hitTest(result, position: position);
    return false;
  }
}
