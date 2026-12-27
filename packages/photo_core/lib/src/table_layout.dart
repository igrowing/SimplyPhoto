import 'dart:math';

/// Number of columns of the table. All rows share them, so that the cells stand below each other (`DET-11`).
const int tableColumns = 4;

/// A cell in a row of the table: which one of the given cells, and how many columns it takes.
typedef TableCell = ({int index, int span});

/// Arranges cells of the [natural] widths in rows of [tableColumns] equal columns that together are [available] wide.
///
/// Each cell gets as many columns as it needs, at most all. A packed group fills as few rows as it can; a later cell
/// may move up into a gap. Otherwise the cells stay in one row. Every row is filled to its end.
///
/// In a packed group the cell [pair] and the one after it always share a row, even if their text must then wrap.
List<List<TableCell>> arrangeCells(List<double> natural, double available, {required bool isPacked, int? pair}) {
  if (pair != null && (pair < 0 || pair + 1 >= natural.length)) {
    throw ArgumentError.value(pair, 'pair', 'must be a cell with another one after it');
  }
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
  // The second cell of the pair comes with the first one.
  final second = pair == null ? null : pair + 1;
  final waiting = [
    for (var i = 0; i < natural.length; i++)
      if (i != second) i,
  ];
  final rows = <List<TableCell>>[];
  while (waiting.isNotEmpty) {
    final row = <TableCell>[];
    var left = tableColumns;
    for (final index in [...waiting]) {
      final secondSpan = second != null && index == pair ? min(needed(second), tableColumns ~/ 2) : 0;
      final span = min(needed(index), tableColumns - secondSpan);
      if (span + secondSpan > left) continue;
      row.add((index: index, span: span));
      if (second != null && index == pair) row.add((index: second, span: secondSpan));
      waiting.remove(index);
      left -= span + secondSpan;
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

/// [value] with places to break the line after each sign that is neither a letter nor a digit (`DET-11`).
///
/// Dates, times and numbers stay whole.
String breakable(String value) => value.replaceAllMapped(
  RegExp(r'(?!(?<=\p{N})[-:.,]\p{N})[^\p{L}\p{M}\p{N}\s](?=\S)', unicode: true),
  (match) => '${match[0]}\u200B',
);
