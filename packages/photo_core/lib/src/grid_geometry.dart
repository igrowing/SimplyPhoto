import 'dart:math' as math;

/// Fewest columns of the gallery (`GAL-2`).
const minColumns = 1;

/// Most columns of the gallery (`GAL-2`).
const maxColumns = 10;

/// The number of columns whose cells come closest to [cellWidth] in a grid [width] wide (`GAL-4`).
int columnsFor({required double width, required double cellWidth}) =>
    (width / cellWidth).round().clamp(minColumns, maxColumns);

/// The number of columns after a pinch by [scale] that began with [columns] (`GAL-3`).
///
/// Under 5 % nothing changes, a clear pinch changes by at least one column.
int columnsAfterPinch({required int columns, required double scale}) {
  if ((scale - 1).abs() < 0.05) return columns;
  final target = (columns / scale).round();
  final next = target == columns ? columns + (scale > 1 ? -1 : 1) : target;
  return next.clamp(minColumns, maxColumns);
}

/// Where the square cells of a gallery lie.
class GridGeometry {
  /// Creates the geometry of a grid with [columns] columns and [gap] between cells.
  const GridGeometry({required this.width, required this.columns, required this.gap, this.top = 0});

  /// Width of the grid.
  final double width;

  /// Number of columns.
  final int columns;

  /// Space between cells, not at the edges (`GAL-1`).
  final double gap;

  /// Room for a heading above the first row (`GAL-37`).
  final double top;

  /// Width and height of a cell.
  double get cell => math.max(0, (width - gap * (columns - 1)) / columns);

  /// Distance from one row to the next.
  double get rowExtent => cell + gap;

  /// The photo at horizontal position [x] and distance [y] from the top, for [count] photos.
  int indexAt({required double x, required double y, required int count}) {
    final column = (x / rowExtent).floor().clamp(0, columns - 1);
    final row = math.max(0, ((y - top) / rowExtent).floor());
    return (row * columns + column).clamp(0, math.max(0, count - 1));
  }

  /// Distance of the row with photo [index] from the top.
  double topOf(int index) => top + (index ~/ columns) * rowExtent;

  /// Height with heading of the grid with [count] photos.
  double heightOf(int count) => count == 0 ? top : top + ((count + columns - 1) ~/ columns) * rowExtent - gap;
}
