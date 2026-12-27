import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';

/// A field of the editor that holds something wrong (EDT-4).
enum PropertyError {
  /// The date cannot be read.
  date,

  /// It is not said what another date means for several photos (EDT-17).
  dateMeaning,

  /// A tag holds a separator (TAG-1).
  tags,

  /// The latitude cannot be read, or only the longitude is there.
  latitude,

  /// The longitude cannot be read, or only the latitude is there.
  longitude,
}

/// What another date means for several photos (EDT-17).
enum DateMeaning {
  /// All get the same date.
  same,

  /// All are moved by the same time.
  shift,
}

/// A text field whose text can replace or follow the old one (EDT-18).
class AppendableText {
  /// Creates the state with the text [initial] of the first photo.
  AppendableText(this.initial) : field = TextEditingController(text: initial);

  /// The text of the first photo.
  final String initial;

  /// The text field.
  final TextEditingController field;

  bool? _isAppended;

  /// Whether the user changed the text.
  bool get isChanged => field.text.trim() != initial.trim();

  /// Whether the text is to follow the old one. A `+` at the start says so too.
  bool get isAppended => _isAppended ?? field.text.trimLeft().startsWith('+');
  set isAppended(bool value) => _isAppended = value;

  /// Forgets the choice, for an emptied field.
  void reset() => _isAppended = null;

  /// The change, `null` if there is none.
  TextChange? get change {
    if (!isChanged) return null;
    final typed = field.text.trim();
    if (!isAppended) return TextChange(typed);
    return TextChange.append(typed.startsWith('+') ? typed.substring(1).trim() : typed);
  }
}

/// State of the properties editor (15.1). Outlives rotation with its screen.
class PropertiesController extends ChangeNotifier {
  /// Creates the state for [count] photos. The fields start with the values of the [first] one (EDT-1). [example] is
  /// another one with a date (EDT-17).
  PropertiesController({required this.first, required this.count, this.example})
    : title = AppendableText(first.title ?? ''),
      description = AppendableText(first.description ?? ''),
      _stars = first.rating ?? 0 {
    for (final field in fields) {
      field.addListener(_onTyped);
    }
  }

  /// The first photo.
  final PhotoDetails first;

  /// Number of photos.
  final int count;

  /// Another photo with a date, if there is one.
  final PhotoDetails? example;

  /// Title.
  final AppendableText title;

  /// Description.
  final AppendableText description;

  /// Date taken.
  late final date = TextEditingController(text: _initialDate);

  /// Tags with commas between them.
  late final tags = TextEditingController(text: first.tags.join(', '));

  /// Latitude in degrees.
  late final latitude = TextEditingController(text: _degrees(first.latitude));

  /// Longitude in degrees.
  late final longitude = TextEditingController(text: _degrees(first.longitude));

  /// All text fields.
  List<TextEditingController> get fields => [title.field, description.field, date, tags, latitude, longitude];

  String get _initialDate => switch (first.taken) {
    final taken? => formatDayAndTime(taken),
    null => '',
  };

  static String _degrees(double? value) => value == null ? '' : value.toStringAsFixed(6);

  /// Stars, 0 for none.
  int get stars => _stars;
  int _stars;
  set stars(int value) {
    _stars = value;
    notifyListeners();
  }

  /// What another date means, `null` until the user said it.
  DateMeaning? get dateMeaning => _dateMeaning;
  DateMeaning? _dateMeaning;
  set dateMeaning(DateMeaning? value) {
    _dateMeaning = value;
    _errors.remove(PropertyError.dateMeaning);
    notifyListeners();
  }

  /// What is wrong, after the user tapped OK.
  Set<PropertyError> get errors => _errors;
  final _errors = <PropertyError>{};

  void _onTyped() {
    _errors.clear();
    notifyListeners();
  }

  bool get _isDateChanged => date.text.trim() != _initialDate;

  /// The typed date, `null` if it is none.
  DateTime? get typedDate => parseTypedDate(date.text);

  /// By how much the date of the first photo is moved, `null` if that cannot be said.
  Duration? get shift => switch ((typedDate, first.taken)) {
    (final typed?, final taken?) => typed.difference(taken),
    _ => null,
  };

  /// Whether the user has to say what another date means.
  bool get asksDateMeaning => count > 1 && _isDateChanged && typedDate != null;

  bool get _isPositionChanged =>
      latitude.text.trim() != _degrees(first.latitude) || longitude.text.trim() != _degrees(first.longitude);

  List<String> get _oldTags => distinctTags(first.tags);

  /// The tags typed now, as far as they can be read.
  List<String> get typedTags => distinctTags(tags.text.split(RegExp('[,;\n]')));

  /// Tags of the photo that hold a separator were written by another app, and may stay.
  bool get _areTagsAllowed => typedTags.every((tag) => isTag(tag) || _oldTags.contains(tag));

  /// Whether anything was changed (EDT-5).
  bool get isChanged => change(validates: false)?.isEmpty != true;

  /// Empties all fields.
  void clear() {
    for (final field in fields) {
      field.clear();
    }
    title.reset();
    description.reset();
    stars = 0;
  }

  /// Puts a pasted position into both fields.
  void splitPastedPosition(String text) {
    final both = splitPosition(text);
    if (both == null) return;
    latitude.text = both.$1;
    longitude.text = both.$2;
  }

  /// The position in the fields, `null` if there is none or it cannot be read.
  (double, double)? get typedPosition =>
      switch ((parseDegrees(latitude.text, isLatitude: true), parseDegrees(longitude.text, isLatitude: false))) {
        (final latitude?, final longitude?) => (latitude, longitude),
        _ => null,
      };

  /// Puts a position into the fields.
  void setPosition((double, double) position) {
    latitude.text = _degrees(position.$1);
    longitude.text = _degrees(position.$2);
  }

  /// Adds [tag] to the tags.
  void addTag(String tag) => tags.text = distinctTags([...typedTags, tag]).join(', ');

  /// Applies what the user chose in the tag picker.
  void changeTags({required List<String> added, required List<String> removed}) => tags.text = distinctTags([
    for (final tag in typedTags)
      if (!removed.any((other) => isSameTag(other, tag))) tag,
    ...added,
  ]).join(', ');

  /// What is to be written, only what the user changed (EDT-2). `null` if something is wrong; [errors] then says what.
  MetadataChange? change({bool validates = true}) {
    final errors = <PropertyError>{};
    DateChange? dateChange;
    if (_isDateChanged) {
      final typed = typedDate;
      if (date.text.trim().isEmpty) {
        dateChange = const SetDate(null);
      } else if (typed == null) {
        errors.add(PropertyError.date);
      } else if (count == 1 || _dateMeaning == DateMeaning.same) {
        dateChange = SetDate(typed);
      } else if (shift case final shift? when _dateMeaning == DateMeaning.shift) {
        dateChange = ShiftDate(shift);
      } else {
        errors.add(PropertyError.dateMeaning);
      }
    }
    ({(double, double)? place})? position;
    if (_isPositionChanged) {
      final (latitudeText, longitudeText) = (latitude.text.trim(), longitude.text.trim());
      if (latitudeText.isEmpty && longitudeText.isEmpty) {
        position = (place: null);
      } else {
        final typed = (parseDegrees(latitudeText, isLatitude: true), parseDegrees(longitudeText, isLatitude: false));
        if (typed.$1 == null) errors.add(PropertyError.latitude);
        if (typed.$2 == null) errors.add(PropertyError.longitude);
        final place = validPosition(typed.$1, typed.$2);
        // 0, 0 stands for "no position" (LIB-13).
        if (place == null && errors.isEmpty) errors.addAll([PropertyError.latitude, PropertyError.longitude]);
        if (place != null) position = (place: place);
      }
    }
    if (!_areTagsAllowed) errors.add(PropertyError.tags);
    if (errors.isNotEmpty) {
      if (validates) {
        _errors
          ..clear()
          ..addAll(errors);
        notifyListeners();
      }
      return null;
    }
    final (old, typed) = (_oldTags, typedTags);
    return MetadataChange(
      title: title.change,
      description: description.change,
      date: dateChange,
      position: position,
      rating: _stars == (first.rating ?? 0) ? null : (stars: _stars == 0 ? null : _stars),
      addedTags: [
        for (final tag in typed)
          if (!old.contains(tag)) tag,
      ],
      // Another case of the same letters is another way to write it, so the old one goes.
      removedTags: [
        for (final tag in old)
          if (!typed.contains(tag)) tag,
      ],
    );
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }
}
