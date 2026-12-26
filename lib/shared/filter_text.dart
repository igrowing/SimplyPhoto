import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The conditions of [filter] in short, such as "Pets, cat" (FIL-11).
String describeFilter(PhotoFilter filter, AppLocalizations texts) {
  String? days(DayRange range) => switch ((range.from, range.to)) {
    (null, null) => null,
    (final from?, final to?) when from == to => formatDay(from),
    (final from?, final to?) => '${formatDay(from)} – ${formatDay(to)}',
    (final from?, null) => texts.conditionFrom(formatDay(from)),
    (null, final to?) => texts.conditionUntil(formatDay(to)),
  };
  final modified = days(filter.modified);
  return [
    if (filter.place.trim().isNotEmpty) filter.place.trim().replaceAll(RegExp(r'^/+|/+$'), ''),
    if (filter.words.trim().isNotEmpty) filter.words.trim(),
    ...filter.withTags,
    for (final tag in filter.withoutTags) texts.conditionNot(tag),
    if (filter.isUntagged) texts.conditionNoTags,
    ?days(filter.taken),
    if (modified != null) texts.conditionModified(modified),
    if (filter.isWithoutPosition) texts.conditionNoPosition else if (!filter.area.isEmpty) texts.conditionArea,
    if (filter.minRating > 0) '★' * filter.minRating,
    ?switch (filter.kind) {
      PhotoKind.image => texts.kindPhotos,
      PhotoKind.video => texts.kindVideos,
      null => null,
    },
  ].join(', ');
}
