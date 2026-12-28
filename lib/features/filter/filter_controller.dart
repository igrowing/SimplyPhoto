import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// The text fields of the filter screen (14.1).
enum FilterField {
  /// Album or part of a path.
  place,

  /// Words.
  words,

  /// Tags a photo must have.
  withTags,

  /// Tags a photo must not have.
  withoutTags,

  /// First day of taking.
  takenFrom,

  /// Last day of taking.
  takenTo,

  /// First day of modification.
  modifiedFrom,

  /// Last day of modification.
  modifiedTo,

  /// Smallest latitude.
  south,

  /// Largest latitude.
  north,

  /// First longitude.
  west,

  /// Last longitude.
  east,
}

/// What is wrong with a field (FIL-3).
enum FilterError {
  /// It cannot be read.
  notReadable,

  /// The end of the range is before its beginning.
  reversed,
}

/// State of the filter screen (14.1). Outlives rotation with its screen.
class FilterController extends ChangeNotifier {
  /// Creates the state with the conditions of [initial]. [fixedNames] are the names of the built-in albums on the
  /// screen, in lower case (FIL-10).
  FilterController({required this._photos, required PhotoFilter initial, required this._fixedNames}) {
    for (final field in fields.values) {
      field.addListener(_onTyped);
    }
    load(initial);
    _changes = _photos.changes.listen((_) => unawaited(_count()));
  }

  static final _log = Logger('FilterController');
  static const _pause = Duration(milliseconds: 300);

  final PhotoRepository _photos;
  final Map<String, FixedAlbum> _fixedNames;
  late final StreamSubscription<void> _changes;
  Timer? _timer;
  int _request = 0;
  bool _disposed = false;

  /// The text of each field.
  final fields = {for (final field in FilterField.values) field: TextEditingController()};

  /// The album the user chose, with the text it is valid for.
  (AlbumId, String)? _album;

  /// Text of [field].
  String text(FilterField field) => fields[field]?.text.trim() ?? '';

  void _set(FilterField field, String text) => fields[field]?.text = text;

  /// Only photos without tags.
  bool get isUntagged => _isUntagged;
  bool _isUntagged = false;
  set isUntagged(bool value) {
    _isUntagged = value;
    _onChanged();
  }

  /// Only photos in which nothing was recognized.
  bool get isWithoutLabels => _isWithoutLabels;
  bool _isWithoutLabels = false;
  set isWithoutLabels(bool value) {
    _isWithoutLabels = value;
    _onChanged();
  }

  /// Only photos without a position.
  bool get isWithoutPosition => _isWithoutPosition;
  bool _isWithoutPosition = false;
  set isWithoutPosition(bool value) {
    _isWithoutPosition = value;
    _onChanged();
  }

  /// Fewest stars.
  int get minRating => _minRating;
  int _minRating = 0;
  set minRating(int value) {
    _minRating = value;
    _onChanged();
  }

  /// Only images or only videos.
  PhotoKind? get kind => _kind;
  PhotoKind? _kind;
  set kind(PhotoKind? value) {
    _kind = value;
    _onChanged();
  }

  /// Shows [kind] or not. One of the two is always shown.
  void setShown(PhotoKind kind, {required bool isShown}) {
    final other = kind == PhotoKind.image ? PhotoKind.video : PhotoKind.image;
    this.kind = isShown ? null : other;
  }

  /// Number of photos that fit, `null` while it is not known (FIL-7).
  int? get count => _countNow;
  int? _countNow;

  /// What is wrong, after the user tapped OK.
  Map<FilterField, FilterError> get errors => _errors;
  Map<FilterField, FilterError> _errors = const {};

  /// Fills the fields with the conditions of [filter].
  void load(PhotoFilter filter) {
    String day(DateTime? value) => value == null ? '' : formatDay(value);
    String degrees(double? value) => value == null ? '' : '$value';
    final texts = {
      FilterField.place: filter.place,
      FilterField.words: filter.words,
      FilterField.withTags: filter.withTags.join(', '),
      FilterField.withoutTags: filter.withoutTags.join(', '),
      FilterField.takenFrom: day(filter.taken.from),
      FilterField.takenTo: day(filter.taken.to),
      FilterField.modifiedFrom: day(filter.modified.from),
      FilterField.modifiedTo: day(filter.modified.to),
      FilterField.south: degrees(filter.area.south),
      FilterField.north: degrees(filter.area.north),
      FilterField.west: degrees(filter.area.west),
      FilterField.east: degrees(filter.area.east),
    };
    texts.forEach(_set);
    _album = switch (filter.album) {
      null => null,
      final album => (album, filter.place.trim()),
    };
    _isUntagged = filter.isUntagged;
    _isWithoutLabels = filter.isWithoutLabels;
    _isWithoutPosition = filter.isWithoutPosition;
    _minRating = filter.minRating;
    kind = filter.kind;
  }

  /// Empties all conditions (FIL-4).
  void clear() => load(const PhotoFilter());

  /// Uses [album], which is called [name].
  void setAlbum(AlbumId album, String name) {
    _set(FilterField.place, name);
    _album = (album, name.trim());
    _onChanged();
  }

  /// Uses a part of a path.
  void setPath(String path) => _set(FilterField.place, path);

  /// Adds [tag] to a field of tags.
  void addTag(FilterField field, String tag) =>
      _set(field, distinctTags([...text(field).split(_comma), tag]).join(', '));

  /// Puts [range] into the two fields of days.
  void setDays(FilterField from, FilterField to, DayRange range) {
    _set(from, range.from == null ? '' : formatDay(range.from!));
    _set(to, range.to == null ? '' : formatDay(range.to!));
  }

  /// Uses [area] of the map, to a metre.
  void setArea(PhotoArea area) {
    String degrees(double? value) => value == null ? '' : '${double.parse(value.toStringAsFixed(5))}';
    _isWithoutPosition = false;
    _set(FilterField.south, degrees(area.south));
    _set(FilterField.north, degrees(area.north));
    _set(FilterField.west, degrees(area.west));
    _set(FilterField.east, degrees(area.east));
  }

  /// The area in the fields, as far as it can be read.
  PhotoArea get area => PhotoArea(
    south: parseDegrees(text(FilterField.south), isLatitude: true),
    north: parseDegrees(text(FilterField.north), isLatitude: true),
    west: parseDegrees(text(FilterField.west), isLatitude: false),
    east: parseDegrees(text(FilterField.east), isLatitude: false),
  );

  static final _comma = RegExp('[,;\n]');

  void _onTyped() {
    if (_errors.isNotEmpty) _errors = const {};
    _onChanged();
  }

  void _onChanged() {
    _timer?.cancel();
    _timer = Timer(_pause, () => unawaited(_count()));
    notifyListeners();
  }

  Future<void> _count() async {
    final request = ++_request;
    final (filter, errors) = _read();
    int? count;
    if (errors.isEmpty) {
      try {
        count = await _photos.countOf(filter);
      } on Exception catch (e, s) {
        _log.severe('The photos of a filter could not be counted', e, s);
      }
    }
    // A later request makes this answer worthless.
    if (_disposed || request != _request) return;
    _countNow = count;
    notifyListeners();
  }

  /// The conditions as entered, or `null` if a field is wrong; [errors] then says which (FIL-3).
  PhotoFilter? finish() {
    final (filter, errors) = _read();
    _errors = errors;
    notifyListeners();
    return errors.isEmpty ? filter : null;
  }

  (PhotoFilter, Map<FilterField, FilterError>) _read() {
    final errors = <FilterField, FilterError>{};
    T? value<T>(FilterField field, T? Function(String text) parse) {
      final typed = text(field);
      if (typed.isEmpty) return null;
      final result = parse(typed);
      if (result == null) errors[field] = FilterError.notReadable;
      return result;
    }

    List<String> tags(FilterField field) => value(field, parseTags) ?? const [];
    DayRange days(FilterField from, FilterField to) {
      final range = DayRange(from: value(from, parseDay), to: value(to, parseDay));
      if ((range.from, range.to) case (final first?, final last?) when first.isAfter(last)) {
        errors[to] = FilterError.reversed;
      }
      return range;
    }

    double? degrees(FilterField field, {required bool isLatitude}) =>
        value(field, (text) => parseDegrees(text, isLatitude: isLatitude));
    var area = const PhotoArea();
    if (!_isWithoutPosition) {
      area = PhotoArea(
        south: degrees(FilterField.south, isLatitude: true),
        north: degrees(FilterField.north, isLatitude: true),
        west: degrees(FilterField.west, isLatitude: false),
        east: degrees(FilterField.east, isLatitude: false),
      );
      if ((area.south, area.north) case (final south?, final north?) when south > north) {
        errors[FilterField.north] = FilterError.reversed;
      }
    }
    final place = text(FilterField.place);
    final fixed = _fixedNames[place.toLowerCase()];
    final filter = PhotoFilter(
      place: place,
      album: switch (_album) {
        (final album, final name) when name == place && place.isNotEmpty => album,
        _ => fixed == null ? null : FixedAlbumId(fixed),
      },
      words: text(FilterField.words),
      withTags: tags(FilterField.withTags),
      withoutTags: tags(FilterField.withoutTags),
      isUntagged: _isUntagged,
      isWithoutLabels: _isWithoutLabels,
      taken: days(FilterField.takenFrom, FilterField.takenTo),
      modified: days(FilterField.modifiedFrom, FilterField.modifiedTo),
      area: area,
      isWithoutPosition: _isWithoutPosition,
      minRating: _minRating,
      kind: _kind,
    );
    return (filter, errors);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_changes.cancel());
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }
}
