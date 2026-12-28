import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/top_line.dart';

/// Width of a cell on first use. Gives 2 columns on a phone in portrait (GAL-2).
const double initialCellWidth = 200;

/// State of one gallery: its photos, their order and the size of the cells.
class GalleryController extends ChangeNotifier implements HeadedContent {
  /// Creates the state of a gallery of [source]. Its order and cell size are remembered under [settingsKey]. A
  /// [startOrder] takes the place of the remembered one, and is not remembered (TAB-3).
  GalleryController({
    required this._photos,
    required this._settings,
    required this.source,
    required this._settingsKey,
    this.startOrder,
    this._picked,
  }) : _orderKey = _orderKeyOf(_settingsKey),
       _cellWidthKey = 'gallery.$_settingsKey.cellWidth' {
    _picked?.addListener(notifyListeners);
    scroll.addListener(_followScroll);
  }

  static final _log = Logger('GalleryController');

  static String _orderKeyOf(String settingsKey) => 'gallery.$settingsKey.order';

  /// The order remembered under [settingsKey].
  static Future<SortOrder> rememberedOrder(SettingsStore settings, String settingsKey) async {
    try {
      final text = await settings.read(_orderKeyOf(settingsKey));
      if (text != null) return SortOrder.decode(text);
    } on FormatException catch (e, s) {
      _log.warning('The remembered order of a gallery is damaged and is not used', e, s);
    }
    return SortOrder.initial;
  }

  final PhotoRepository _photos;
  final SettingsStore _settings;
  final String _settingsKey;
  final String _orderKey;
  final String _cellWidthKey;
  StreamSubscription<void>? _subscription;
  int _request = 0;
  bool _disposed = false;

  /// The place in the photos. The one gallery that shows this state scrolls with it.
  final scroll = ScrollController();

  @override
  ValueListenable<bool> get isScrolled => _isScrolled;
  final _isScrolled = ValueNotifier(false);

  void _followScroll() => _isScrolled.value = scroll.hasClients && scroll.offset > 0;

  @override
  int? get shownCount => _list?.length;

  @override
  void showBeginning() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  /// Which photos are shown.
  final PhotoSource source;

  /// The order it opens in, `null` for the remembered one.
  final SortOrder? startOrder;

  /// The photos in the order shown, `null` until they are known.
  PhotoList? get photos => _list;
  PhotoList? _list;

  /// When a photo in the recycle bin is deleted for good, in seconds. `null` if it is not in the bin (ALB-8).
  int? expiryOf(PhotoId id) => _expiries[id];
  Map<PhotoId, int> _expiries = const {};

  /// Whether more photos may appear by themselves.
  bool get isReading => _photos.isReading;

  /// Whether the last attempt to read the photos failed.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  /// The sort order.
  SortOrder get order => _order;
  late SortOrder _order = startOrder ?? SortOrder.initial;

  /// The width of a cell the user chose. It is kept after rotation (GAL-4).
  double get cellWidth => _cellWidth;
  double _cellWidth = initialCellWidth;

  /// The photo last seen in the viewer. The gallery keeps it in view (GAL-9).
  PhotoId? get lastViewed => _lastViewed;
  PhotoId? _lastViewed;

  /// The photos chosen for another app, in all galleries together (GAL-33).
  final ValueListenable<List<PhotoId>>? _picked;

  /// Whether photos are chosen for another app.
  bool get isPicking => _picked != null;

  final _selected = <int>{};

  /// Whether photos are being selected (7).
  bool get isSelecting => _selected.isNotEmpty;

  /// Number of selected photos.
  int get selectedCount => _selected.length;

  /// Whether [id] is selected.
  bool isSelected(PhotoId id) => _picked?.value.contains(id) ?? _selected.contains(id.value);

  /// The selected photos in the order shown.
  List<PhotoId> get selectedPhotos => [
    for (final id in _list?.ids ?? const <int>[])
      if (_selected.contains(id)) PhotoId(id),
  ];

  /// Adds the photo at [index] to the selection or takes it away (SEL-2). The last one taken away ends it (SEL-5).
  void toggleSelected(int index) {
    final list = _list;
    if (list == null || index >= list.length) return;
    final id = list.ids[index];
    if (!_selected.remove(id)) _selected.add(id);
    notifyListeners();
  }

  /// Selects the photo at [index] and all between it and the nearest selected one (SEL-1, SEL-3).
  void selectUpTo(int index) {
    final list = _list;
    if (list == null || index >= list.length) return;
    final (first, last) = rangeToNearest(
      index,
      length: list.length,
      isSelected: (other) => _selected.contains(list.ids[other]),
    );
    _selected.addAll(list.ids.getRange(first, last + 1));
    notifyListeners();
  }

  /// Selects every photo.
  void selectAll() {
    _selected.addAll(_list?.ids ?? const []);
    notifyListeners();
  }

  /// Ends selecting. Returns whether photos were selected.
  bool clearSelection() {
    if (_selected.isEmpty) return false;
    _selected.clear();
    notifyListeners();
    return true;
  }

  /// The viewer shows [id] now.
  void showPhoto(PhotoId id) {
    // The album may be gone while its photo is still open in the viewer.
    if (_disposed) return;
    _lastViewed = id;
    notifyListeners();
  }

  /// Reads the remembered settings and the photos, and follows changes from then on.
  Future<void> load() async {
    await _readSettings();
    if (_disposed) return;
    _subscription = _photos.changes.listen((_) => unawaited(_read()));
    await _read();
  }

  Future<void> _readSettings() async {
    if (startOrder == null) _order = await rememberedOrder(_settings, _settingsKey);
    try {
      final width = await _settings.read(_cellWidthKey);
      if (width != null) _cellWidth = double.parse(width);
    } on FormatException catch (e, s) {
      _log.warning('The remembered cell size of a gallery is damaged and is not used', e, s);
    }
  }

  /// Follows another gallery that has the same settings, such as that of a search (GAL-29).
  Future<void> reloadSettings() async {
    final before = _order;
    await _readSettings();
    if (_disposed) return;
    notifyListeners();
    if (_order != before) await _read();
  }

  Future<void> _read() async {
    final request = ++_request;
    PhotoList? found;
    var expiries = const <PhotoId, int>{};
    try {
      found = await _photos.photos(source, _order);
      if (source.isRecycleBin) expiries = await _photos.binExpiries();
    } on Exception catch (e, s) {
      _log.severe('The photos of a gallery could not be read', e, s);
    }
    // A later request makes this answer worthless.
    if (_disposed || request != _request) return;
    _hasFailed = found == null;
    if (found != null) {
      _list = found;
      _expiries = expiries;
      if (_selected.isNotEmpty) _selected.retainAll(found.ids.toSet());
    }
    notifyListeners();
  }

  /// The user chose [field] in the list of orders (GAL-28).
  Future<void> chooseOrder(SortField field) async {
    _order = _order.choose(field);
    notifyListeners();
    await (startOrder == null ? _settings.write(_orderKey, _order.encode()) : Future<void>.value(), _read()).wait;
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
    _picked?.removeListener(notifyListeners);
    scroll.dispose();
    _isScrolled.dispose();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
