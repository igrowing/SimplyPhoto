import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';

/// Width of a cell on first use. Gives 2 columns on a phone in portrait (GAL-2).
const double initialCellWidth = 200;

/// State of one gallery: its photos, their order and the size of the cells.
class GalleryController extends ChangeNotifier {
  /// Creates the state of a gallery of [source]. Its order and cell size are remembered under [settingsKey].
  GalleryController({required this._photos, required this._settings, required this.source, required String settingsKey})
    : _orderKey = 'gallery.$settingsKey.order',
      _cellWidthKey = 'gallery.$settingsKey.cellWidth';

  static final _log = Logger('GalleryController');

  final PhotoRepository _photos;
  final SettingsStore _settings;
  final String _orderKey;
  final String _cellWidthKey;
  StreamSubscription<void>? _subscription;
  int _request = 0;
  bool _disposed = false;

  /// Which photos are shown.
  final PhotoSource source;

  /// The photos in the order shown, `null` until they are known.
  PhotoList? get photos => _list;
  PhotoList? _list;

  /// Whether more photos may appear by themselves.
  bool get isReading => _photos.isReading;

  /// Whether the last attempt to read the photos failed.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  /// The sort order.
  SortOrder get order => _order;
  SortOrder _order = SortOrder.initial;

  /// The width of a cell the user chose. It is kept after rotation (GAL-4).
  double get cellWidth => _cellWidth;
  double _cellWidth = initialCellWidth;

  /// The photo last seen in the viewer. The gallery keeps it in view (GAL-9).
  PhotoId? get lastViewed => _lastViewed;
  PhotoId? _lastViewed;

  /// The viewer shows [id] now.
  void showPhoto(PhotoId id) {
    // The album may be gone while its photo is still open in the viewer.
    if (_disposed) return;
    _lastViewed = id;
    notifyListeners();
  }

  /// Reads the remembered settings and the photos, and follows changes from then on.
  Future<void> load() async {
    try {
      final (order, width) = await (_settings.read(_orderKey), _settings.read(_cellWidthKey)).wait;
      if (order != null) _order = SortOrder.decode(order);
      if (width != null) _cellWidth = double.parse(width);
    } on FormatException catch (e, s) {
      _log.warning('Remembered settings of a gallery are damaged and are not used', e, s);
    }
    if (_disposed) return;
    _subscription = _photos.changes.listen((_) => unawaited(_read()));
    await _read();
  }

  Future<void> _read() async {
    final request = ++_request;
    PhotoList? found;
    try {
      found = await _photos.photos(source, _order);
    } on Exception catch (e, s) {
      _log.severe('The photos of a gallery could not be read', e, s);
    }
    // A later request makes this answer worthless.
    if (_disposed || request != _request) return;
    _hasFailed = found == null;
    if (found != null) _list = found;
    notifyListeners();
  }

  /// The user chose [field] in the list of orders (GAL-28).
  Future<void> chooseOrder(SortField field) async {
    _order = _order.choose(field);
    notifyListeners();
    await (_settings.write(_orderKey, _order.encode()), _read()).wait;
  }

  /// The user chose another cell size.
  Future<void> setCellWidth(double width) async {
    if (width <= 0) throw ArgumentError.value(width, 'width', 'must be positive');
    if (width == _cellWidth) return;
    _cellWidth = width;
    notifyListeners();
    await _settings.write(_cellWidthKey, '$width');
  }

  /// The value of the photo at [index] in the current order, `null` if it has none.
  Future<SortValue?> sortValueAt(int index) async {
    final list = _list;
    if (list == null || index < 0 || index >= list.length) return null;
    return _photos.sortValue(list[index].id, _order.field);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
