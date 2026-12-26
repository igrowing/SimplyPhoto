import 'package:photo_core/src/metadata/photo_metadata.dart';
import 'package:photo_core/src/tags.dart';

/// Another title or description.
class TextChange {
  /// Replaces the text by [text]. An empty one erases it (`EDT-3`).
  const TextChange(this.text) : isAppended = false;

  /// Appends [text] to the text of each photo, unless it is in it already (`EDT-18`).
  const TextChange.append(this.text) : isAppended = true;

  /// The typed text.
  final String text;

  /// Whether the old text stays.
  final bool isAppended;

  /// The text after the change, `null` if there is none.
  String? applyTo(String? old) {
    final typed = text.trim();
    if (!isAppended || old == null || old.trim().isEmpty) return typed.isEmpty ? null : typed;
    return old.contains(typed) ? old : '$old $typed';
  }
}

/// Another date taken (`EDT-17`).
sealed class DateChange {
  const DateChange();

  /// The date after the change, `null` if there is none.
  DateTime? applyTo(DateTime? old);
}

/// The same date for all photos, or none.
final class SetDate extends DateChange {
  /// Creates the change.
  const SetDate(this.date);

  /// As the camera's clock should have shown it, in UTC. `null` erases the date.
  final DateTime? date;

  @override
  DateTime? applyTo(DateTime? old) => date;
}

/// Moves the date of each photo by the same time. A photo without a date stays without one.
final class ShiftDate extends DateChange {
  /// Creates the change.
  const ShiftDate(this.by);

  /// Later if positive.
  final Duration by;

  @override
  DateTime? applyTo(DateTime? old) => old?.add(by);
}

/// What the user changed in one or several photos. Everything else stays as it is in each photo (`EDT-2`).
class MetadataChange {
  /// Creates a change. `null` means unchanged.
  const MetadataChange({
    this.title,
    this.description,
    this.date,
    this.position,
    this.rating,
    this.addedTags = const [],
    this.removedTags = const [],
  });

  /// Another title.
  final TextChange? title;

  /// Another description.
  final TextChange? description;

  /// Another date taken.
  final DateChange? date;

  /// Another position in degrees. A place of `null` erases it.
  final ({(double, double)? place})? position;

  /// Other stars. A value of `null` erases them.
  final ({int? stars})? rating;

  /// Tags that each photo gets.
  final List<String> addedTags;

  /// Tags that each photo loses.
  final List<String> removedTags;

  /// Whether nothing is to be done.
  bool get isEmpty =>
      title == null &&
      description == null &&
      date == null &&
      position == null &&
      rating == null &&
      addedTags.isEmpty &&
      removedTags.isEmpty;

  /// [old] after this change.
  PhotoMetadata applyTo(PhotoMetadata old) {
    final (latitude, longitude) = switch (position) {
      null => (old.latitude, old.longitude),
      (:final place) => (place?.$1, place?.$2),
    };
    return PhotoMetadata(
      title: title == null ? old.title : title?.applyTo(old.title),
      description: description == null ? old.description : description?.applyTo(old.description),
      taken: date == null ? old.taken : date?.applyTo(old.taken),
      latitude: latitude,
      longitude: longitude,
      rating: switch (rating) {
        null => old.rating,
        (:final stars) => stars,
      },
      tags: addedTags.isEmpty && removedTags.isEmpty
          ? old.tags
          : distinctTags([
              for (final tag in old.tags ?? const <String>[])
                if (!removedTags.any((removed) => isSameTag(removed, tag))) tag,
              ...addedTags,
            ]),
    );
  }
}

/// What the app knows about a photo: what the file says, with what only the library knows (`LIB-16`). Tags of both stay.
PhotoMetadata mergeMetadata(PhotoMetadata file, PhotoMetadata library) {
  final all = file.orElse(library);
  final tags = distinctTags([...?file.tags, ...?library.tags]);
  return PhotoMetadata(
    title: all.title,
    description: all.description,
    taken: all.taken,
    latitude: all.latitude,
    longitude: all.longitude,
    rating: all.rating,
    tags: tags.isEmpty ? all.tags : tags,
  );
}
