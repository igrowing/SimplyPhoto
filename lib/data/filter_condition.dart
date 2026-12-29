import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/metadata_rows.dart';
import 'package:sqlite3/common.dart';

/// A condition of SQL with its parameters.
typedef Condition = (String, List<Object?>);

/// The condition for photos in one of [folders].
Condition inFolders(Iterable<PhotoFolder> folders) => folders.isEmpty
    ? ('0', const [])
    : (
        '(volume, folder) IN (VALUES ${List.filled(folders.length, '(?, ?)').join(', ')})',
        [
          for (final folder in folders) ...[folder.volume, folder.path],
        ],
      );

/// The folders of the albums the user means by [place] (FIL-10). None if it is a part of a path. [folders] are all
/// folders with photos.
List<PhotoFolder> foldersNamed(String place, List<PhotoFolder> folders) {
  final name = place.trim().toLowerCase();
  return [
    for (final folder in folders)
      // The folders of a messenger have no album of their own.
      if (switch (messengerOf(folder.path)) {
        null => isNamedFolder(folder, place),
        final messenger => messenger.title.toLowerCase() == name,
      })
        folder,
  ];
}

/// Place of the labels among the texts of [idsWithText].
const _labelColumn = 4;

/// Finds the photos whose path fits [place] and whose texts hold all [words] (SEA-2). Either may be empty.
///
/// SQLite ignores the case of English letters only, so this is done in Dart, on the isolate of the database. Functions
/// of our own inside SQL are no way: a connection is used by several isolates.
///
/// [townNames] are the names of the towns by their numbers, [labelNames] the texts for each label. [personNames] is SQL
/// for the names of the persons in a photo.
Future<List<int>> Function(CommonDatabase) idsWithText({
  required String place,
  required String words,
  required Map<int, String> townNames,
  Map<String, String> labelNames = const {},
  String personNames = 'NULL',
}) => (db) async {
  final (wanted, pattern) = (searchedWords(words), place.trim().isEmpty ? null : PathPattern(place));
  final texts = wanted.isEmpty
      ? ''
      : ', title, description, CASE WHEN marks > 0 THEN '
            '(SELECT group_concat(tag, char(10)) FROM photo_tag WHERE photo_id = photo.id) END, '
            '(SELECT text FROM address WHERE id = photo.address), labels, town, $personNames';
  // Many photos have the same labels.
  final labelTexts = <String, String>{};
  String textOf(String labels) =>
      labelTexts.putIfAbsent(labels, () => [for (final label in labelsOf(labels)) ?labelNames[label]].join('\n'));
  String? textAt(int column, Object? value) => switch (value) {
    final int town => townNames[town],
    final String labels when column == _labelColumn => textOf(labels),
    _ => value as String?,
  };
  return [
    for (final [id, path, ...others] in db.select('SELECT id, path$texts FROM photo WHERE missing_since IS NULL').rows)
      if (pattern?.fits(path! as String) ?? true)
        if ([path, for (final (i, other) in others.indexed) ?textAt(i, other)].join('\n').toLowerCase()
            case final content when wanted.every(content.contains))
          id! as int,
  ];
};

/// Everything [filter] asks for, except its album, path and words.
Condition filterCondition(PhotoFilter filter) {
  final conditions = <Condition>[];
  void add(String sql, [List<Object?> parameters = const []]) => conditions.add((sql, parameters));

  const hasTag = 'id IN (SELECT photo_id FROM photo_tag WHERE tag = ?)';
  if (filter.withTags.isNotEmpty || filter.isUntagged) {
    final all = [for (final _ in filter.withTags) hasTag].join(' AND ');
    // A favourite has the tag `favorite`, so it is not without tags.
    final either = [if (all.isNotEmpty) '($all)', if (filter.isUntagged) isUntaggedRow].join(' OR ');
    add('($either)', filter.withTags);
  }
  for (final tag in filter.withoutTags) {
    add('NOT $hasTag', [tag]);
  }
  if (filter.isWithoutLabels) {
    // Also photos that were given up (AUT-15). Before a new recognition the old result counts.
    add("(labels = '' OR labels IS NULL AND label_state >= $labelAttempts)");
  }
  final PhotoFilter(:taken, :modified, :area) = filter;
  // Up to the midnight after the last day (FIL-2).
  if (taken.from case final day?) add('taken >= ?', [day.millisecondsSinceEpoch]);
  if (taken.to case final day?) add('taken < ?', [day.add(const Duration(days: 1)).millisecondsSinceEpoch]);
  int local(DateTime day, int more) => DateTime(day.year, day.month, day.day + more).millisecondsSinceEpoch ~/ 1000;
  if (!modified.isEmpty) add('modified > 0');
  if (modified.from case final day?) add('modified >= ?', [local(day, 0)]);
  if (modified.to case final day?) add('modified < ?', [local(day, 1)]);
  if (filter.isWithoutPosition) {
    add('latitude IS NULL');
  } else {
    if (area.south case final value?) add('latitude >= ?', [value]);
    if (area.north case final value?) add('latitude <= ?', [value]);
    switch ((area.west, area.east)) {
      case (final west?, final east?) when west > east:
        add('(longitude >= ? OR longitude <= ?)', [west, east]);
      case (final west, final east):
        if (west != null) add('longitude >= ?', [west]);
        if (east != null) add('longitude <= ?', [east]);
    }
  }
  if (filter.minRating > 0) add('rating >= ?', [filter.minRating]);
  if (filter.kind case final kind?) add('kind = ${kind.index}');
  return conditions.isEmpty
      ? ('1', const [])
      : (conditions.map((condition) => condition.$1).join(' AND '), [for (final (_, values) in conditions) ...values]);
}
