import 'package:photo_core/photo_core.dart';
import 'package:sqlite_async/sqlite_async.dart';

const _favourite = 1;
const _otherTags = 2;

/// Condition for favourites.
const isFavouriteRow = '(marks > 0 AND marks & $_favourite)';

/// Condition for photos with other tags.
const isTaggedRow = '(marks > 0 AND marks & $_otherTags)';

/// Condition for photos without any tag.
const isUntaggedRow = '(marks = 0)';

/// The columns [metadataOf] needs.
const metadataColumns =
    'title, description, taken, latitude, longitude, rating, '
    '(SELECT group_concat(tag, char(31)) FROM photo_tag WHERE photo_id = photo.id) AS tags';

/// What the library knows about a photo.
PhotoMetadata metadataOf(Map<String, dynamic> row) => PhotoMetadata(
  title: row['title'] as String?,
  description: row['description'] as String?,
  taken: switch (row['taken']) {
    final int taken => DateTime.fromMillisecondsSinceEpoch(taken, isUtc: true),
    _ => null,
  },
  latitude: row['latitude'] as double?,
  longitude: row['longitude'] as double?,
  rating: row['rating'] as int?,
  tags: (row['tags'] as String?)?.split('\u001F'),
);

/// The marks stored in a row.
PhotoMarks marksOf(int marks) =>
    PhotoMarks(isFavourite: marks & _favourite != 0, hasOtherTags: marks & _otherTags != 0);

/// Stores [metadata] of the photos with these ids, and that their files were read.
Future<void> saveMetadata(SqliteWriteContext tx, Iterable<(int, PhotoMetadata)> photos) async {
  await tx.executeBatch(
    // Town and address belong to the position.
    'UPDATE photo SET title = ?1, description = ?2, taken = ?3, latitude = ?4, longitude = ?5, rating = ?6, '
    'marks = ?7, metadata_read = 1, known = 1, '
    'town = CASE WHEN latitude IS ?4 AND longitude IS ?5 THEN town END, '
    'address = CASE WHEN latitude IS ?4 AND longitude IS ?5 THEN address END WHERE id = ?8',
    [
      for (final (id, metadata) in photos)
        [
          metadata.title,
          metadata.description,
          metadata.taken?.millisecondsSinceEpoch,
          metadata.latitude,
          metadata.longitude,
          metadata.rating,
          _marksFor(metadata.tags ?? const []),
          id,
        ],
    ],
  );
  await tx.executeBatch('DELETE FROM photo_tag WHERE photo_id = ?', [
    for (final (id, _) in photos) [id],
  ]);
  await tx.executeBatch('INSERT OR IGNORE INTO photo_tag (photo_id, tag) VALUES (?, ?)', [
    for (final (id, metadata) in photos)
      for (final tag in metadata.tags ?? const <String>[]) [id, tag],
  ]);
}

int _marksFor(List<String> tags) {
  final isFavourite = hasFavorite(tags);
  return (isFavourite ? _favourite : 0) | (tags.length > (isFavourite ? 1 : 0) ? _otherTags : 0);
}
