/// Number of columns of the table. All rows share them, so that the cells stand below each other (`DET-11`).
const int tableColumns = 4;

/// A cell in a row of the table: which one of the given cells, and how many columns it takes.
typedef TableCell = ({int index, int span});

/// Arranges cells of the [natural] widths in rows of [tableColumns] equal columns that together are [available] wide.
///
/// Each cell gets as many columns as it needs, at most all. A packed group fills as few rows as it can; a later cell
/// may move up into a gap. Otherwise the cells stay in one row. Every row is filled to its end.
List<List<TableCell>> arrangeCells(List<double> natural, double available, {required bool isPacked}) {
  int needed(int index) {
    for (final span in const [1, 2]) {
      if (natural[index] <= available * span / tableColumns) return span;
    }
    return tableColumns;
  }

  if (natural.isEmpty) return const [];
  if (!isPacked && natural.length <= 2) {
    if (natural.length == 1) {
      return const [
        [(index: 0, span: tableColumns)],
      ];
    }
    // Halves, unless the second one is long and the first one short.
    final first = needed(0) == 1 && needed(1) == tableColumns ? 1 : tableColumns ~/ 2;
    return [
      [(index: 0, span: first), (index: 1, span: tableColumns - first)],
    ];
  }
  final waiting = [for (var i = 0; i < natural.length; i++) i];
  final rows = <List<TableCell>>[];
  while (waiting.isNotEmpty) {
    final row = <TableCell>[];
    var left = tableColumns;
    for (final index in [...waiting]) {
      final span = needed(index);
      if (span > left) continue;
      row.add((index: index, span: span));
      waiting.remove(index);
      left -= span;
      if (left == 0) break;
    }
    // The narrowest cells grow, the later ones first.
    while (left > 0) {
      var grown = row.length - 1;
      for (var i = grown; i >= 0; i--) {
        if (row[i].span < row[grown].span) {
          grown = i;
        }
      }
      row[grown] = (index: row[grown].index, span: row[grown].span + 1);
      left--;
    }
    rows.add(row);
  }
  return rows;
}

/// One row of cells that take [spans] columns, whatever their text. Columns that are left go to the widest cell, so that
/// the last cell keeps its place if one before it is missing.
List<TableCell> fixedCells(List<int> spans) {
  final left = tableColumns - spans.fold<int>(0, (sum, span) => sum + span);
  if (spans.isEmpty || left < 0 || spans.any((span) => span < 1)) {
    throw ArgumentError.value(spans, 'spans', 'must be one to $tableColumns columns together');
  }
  var widest = 0;
  for (var i = 1; i < spans.length; i++) {
    if (spans[i] > spans[widest]) widest = i;
  }
  return [for (final (i, span) in spans.indexed) (index: i, span: i == widest ? span + left : span)];
}

/// [value] with places to break the line after each sign that is neither a letter nor a digit (`DET-11`).
///
/// Dates, times and numbers stay whole.
String breakable(String value) => value.replaceAllMapped(
  RegExp(r'(?!(?<=\p{N})[-:.,]\p{N})[^\p{L}\p{M}\p{N}\s](?=\S)', unicode: true),
  (match) => '${match[0]}\u200B',
);
