import 'dart:ui';

import 'package:maplibre/maplibre.dart' as ml;

/// The land of the dark map. Everything else is told apart from it.
const darkMapLand = Color(0xFF15171A);

/// Names of towns, streets and countries on the dark map.
const darkMapText = Color(0xFFDDE0E5);

/// More than the map can be zoomed.
const double _alwaysNamed = 24;

const _water = Color(0xFF123A5A);
const _river = Color(0xFF3F7CA8);
const _park = Color(0xFF1C3322);
const _building = Color(0xFF2B2F35);
const _buildingEdge = Color(0xFF4B515A);
const _edge = Color(0xFF07080A);
const _path = Color(0xFF686F79);
const _street = Color(0xFF737B86);
const _mainRoad = Color(0xFFA2A9B3);
const _motorway = Color(0xFFD0A45F);
const _railway = Color(0xFF7C828B);
const _border = Color(0xFF9299A3);

/// Lines of the dark map that have to be seen on [darkMapLand], by the name of their layer (MAP-29).
const darkMapLines = {
  'waterway': _river,
  'highway_path': _path,
  'highway_minor': _street,
  'highway_major_inner': _mainRoad,
  'highway_major_subtle': _mainRoad,
  'highway_motorway_inner': _motorway,
  'highway_motorway_subtle': _motorway,
  'road_pier': _path,
  'aeroway-taxiway': _path,
  'aeroway-runway': _street,
  'railway_transit': _railway,
  'railway_minor': _railway,
  'railway': _railway,
  'boundary_state': _border,
  'boundary_country_z0-4': _border,
  'boundary_country_z5-': _border,
};

/// The dark edges of wide lines, and the gaps in dashed ones.
const _edges = {
  'highway_major_casing': _edge,
  'highway_motorway_casing': _edge,
  'aeroway-runway-casing': _edge,
  'railway_transit_dashline': darkMapLand,
  'railway_minor_dashline': darkMapLand,
  'railway_dashline': darkMapLand,
};

const _areas = {
  'water': _water,
  'landcover_wood': _park,
  'landuse_park': _park,
  'building': _building,
  'aeroway-area': _building,
  'road_area_pier': _building,
};

/// Names of places on the dark map, by the name of their layer.
const _placeNames = ['place_city_large', 'place_city', 'place_town', 'place_village', 'place_suburb', 'place_other'];

/// Makes the dark style of the map images readable: it draws nearly black streets on black (MAP-29).
///
/// A layer the style does not have any more is left out, as the server may change it at any time.
void lightenDarkMap(ml.StyleController style) {
  final layers = style.layers;
  layers.get<ml.BackgroundStyleLayer>('background')?.color = const ml.Expression.literal(darkMapLand);
  for (final MapEntry(:key, :value) in _areas.entries) {
    layers.get<ml.FillStyleLayer>(key)?.color = ml.Expression.literal(value);
  }
  layers.get<ml.FillStyleLayer>('building')?.outlineColor = const ml.Expression.literal(_buildingEdge);
  for (final MapEntry(:key, :value) in {...darkMapLines, ..._edges}.entries) {
    layers.get<ml.LineStyleLayer>(key)?.color = ml.Expression.literal(value);
  }
  for (final layer in layers.whereType<ml.SymbolStyleLayer>()) {
    layer
      ..textColor = const ml.Expression.literal(darkMapText)
      ..textHaloColor = const ml.Expression.literal(_edge);
  }
  // The style drops them before the names of the streets come, unlike the light one (MAP-30).
  for (final name in _placeNames) {
    layers.get<ml.SymbolStyleLayer>(name)
      ?..maxZoom = _alwaysNamed
      // Without a change of the layout, map images that are already there keep their missing names. The spacing only
      // concerns names along a line, so nothing else changes.
      ..spacing = const ml.Expression.literal(251);
  }
}
