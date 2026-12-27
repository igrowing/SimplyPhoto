import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_views.dart';

/// Shows what other apps ask for (25.1), and returns to them when the user has closed it.
class AppRequests {
  /// Creates it. What is asked for is shown above [_screen].
  AppRequests({required this._services, required this._views, required this._commands, required this._screen});

  static final _log = Logger('AppRequests');

  final AppServices _services;
  final AppPhotoViews _views;
  final PhotoCommands _commands;
  final BuildContext Function() _screen;
  StreamSubscription<AppRequest?>? _later;

  /// Counts the requests. Only the latest one returns to its app.
  int _turn = 0;

  /// The screen of the latest request that shows a photo.
  Route<void>? _shown;

  /// Follows the requests. Returns whether the app was started by one.
  Future<bool> start() async {
    _later = _services.requests.later.listen((request) => unawaited(_answer(request)));
    final AppRequest? first;
    try {
      first = await _services.requests.first();
    } on PlatformException catch (e, s) {
      _log.severe('It is not known why the app was started', e, s);
      return false;
    }
    if (first == null) return false;
    unawaited(_answer(first));
    return true;
  }

  /// Stops following.
  void dispose() => unawaited(_later?.cancel());

  Future<void> _answer(AppRequest? request) async {
    // Whoever the phone was lent to stays where they are (PIN-3).
    if (_services.pinned.value) return;
    final turn = ++_turn;
    // The user opened the app: there is nothing to return to.
    if (request == null || !_screen().mounted) return;
    if (_shown case final old? when old.isCurrent) Navigator.of(_screen()).removeRoute(old);
    _shown = null;
    var isFinished = true;
    try {
      isFinished = await _show(request);
    } on Exception catch (e, s) {
      _log.severe('A request of another app could not be fulfilled', e, s);
      if (_screen().mounted) await _tell((texts) => texts.requestFailed);
    }
    // A message with "Undo" would be lost.
    if (!isFinished || turn != _turn || _commands.isTelling) return;
    try {
      await _services.requests.leave();
    } on PlatformException catch (e, s) {
      _log.warning('The app could not go back to the other one', e, s);
    }
  }

  /// Returns whether the user is done here.
  Future<bool> _show(AppRequest request) async {
    switch (request) {
      case ViewPhoto(:final file, :final kind):
        await _showPhoto(file, kind);
      case OpenFolder(:final pattern):
        await _views.open(
          _screen(),
          PhotoScreen.gallery,
          FilteredPhotos(PhotoFilter(place: pattern)),
          title: pattern.replaceAll('%', '*'),
        );
      case EditPhoto(:final file):
        return !await _edit(file);
      case OpenAlbum(:final file):
        await _openAlbum(file);
      case ViewPlace(:final place):
        await _showPlace(place);
      case MissingFile(:final name):
        await _tell((texts) => name.isEmpty ? texts.photoMissingUnnamed : texts.photoMissing(name));
      case RefusedRequest(:final name):
        await _tell((texts) => name.isEmpty ? texts.requestRefused : texts.fileRefused(name));
      case PickPhotos() || PickPosition():
        // They have a screen of their own.
        await _tell((texts) => texts.requestRefused);
    }
    return true;
  }

  Future<void> _tell(String Function(AppLocalizations texts) text) => showDialog<void>(
    context: _screen(),
    builder: (context) {
      final texts = AppLocalizations.of(context);
      return AlertDialog(
        content: SingleChildScrollView(child: Text(text(texts))),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(texts.ok))],
      );
    },
  );

  /// Shows the photo with the others of its folder (VIE-22), or alone until the folder is read (VIE-23).
  Future<void> _showPhoto(ForeignFile file, PhotoKind kind) async {
    final photos = _services.photos;
    final done = Completer<void>();
    void follow(Route<void> route) {
      _shown = route;
      unawaited(
        route.popped.then((_) {
          // Not if the viewer of the whole folder took its place.
          if ((_shown == route || _shown == null) && !done.isCompleted) done.complete();
        }),
      );
    }

    final known = await photos.find(file);
    final route = known == null ? await _viewerOfOne(photos.openForeign(file, kind)) : await _viewerOf(known, file);
    if (!_screen().mounted) return;
    follow(route);
    unawaited(Navigator.of(_screen()).push(route));
    if (known == null) {
      final found = await _readFolder(file, tells: true);
      if (found != null && _shown == route && route.isCurrent && _screen().mounted) {
        final whole = await _viewerOf(found, file);
        if (_shown == route && route.isCurrent && _screen().mounted) {
          follow(whole);
          _putAbove(route, whole);
        }
      }
    }
    await done.future;
  }

  /// Opens [whole] and then takes [single] away. Replacing it at once would leave the new one invisible, as the
  /// pictures that fly between screens wait for the old one.
  void _putAbove(Route<void> single, PageRoute<void> whole) {
    final navigator = Navigator.of(_screen());
    unawaited(navigator.push(whole));
    void remove() {
      if (single.isActive) navigator.removeRoute(single);
    }

    whole.animation?.addStatusListener((status) {
      if (status.isCompleted) remove();
    });
    unawaited(whole.popped.then((_) => remove()));
  }

  Future<PageRoute<void>> _viewerOfOne(PhotoId id) async {
    final source = ChosenPhotos.of([id]);
    final list = await _services.photos.photos(source, SortOrder.initial);
    return _views.viewerOf(list, 0, source: source, order: SortOrder.initial, scope: Object());
  }

  Future<PageRoute<void>> _viewerOf(PhotoId id, ForeignFile file) async {
    final folder = file.folder;
    if (folder == null) return _viewerOfOne(id);
    final source = AlbumPhotos(FolderAlbumId(folder));
    final list = await _services.photos.photos(source, SortOrder.initial);
    final index = list.ids.indexOf(id.value);
    // The folder may be hidden in the app.
    if (index < 0) return _viewerOfOne(id);
    return _views.viewerOf(list, index, source: source, order: SortOrder.initial, scope: Object());
  }

  /// Reads the folder of [file] and looks for the file in it.
  Future<PhotoId?> _readFolder(ForeignFile file, {required bool tells}) async {
    final folder = file.folder;
    if (folder == null || _services.appSettings.library.isHidden(folder)) return null;
    if (tells && _screen().mounted) {
      final texts = AppLocalizations.of(_screen());
      ScaffoldMessenger.of(_screen()).showSnackBar(SnackBar(content: Text(texts.readingNewPhotos)));
    }
    try {
      await _services.photos.readFolder(folder);
      return await _services.photos.find(file);
    } on Exception catch (e, s) {
      // The photo itself is seen all the same.
      _log.warning('The folder of an opened photo could not be read', e, s);
      return null;
    }
  }

  /// Opens the properties of the photo. Returns whether they were changed.
  Future<bool> _edit(ForeignFile file) async {
    final id = await _services.photos.find(file) ?? await _readFolder(file, tells: false);
    if (!_screen().mounted) return false;
    if (id == null) {
      await _tell((texts) => texts.editOnlyStored);
      return false;
    }
    return _commands.editProperties(_screen(), [id]);
  }

  Future<void> _openAlbum(ForeignFile file) async {
    final PhotoFilter filter;
    final SortOrder order;
    try {
      (filter, order) = decodeSavedAlbum(await _services.requests.readText(file));
    } on FormatException catch (e, s) {
      _log.warning('An album file of another app cannot be understood', e, s);
      return _tell((texts) => texts.albumRefused(file.name));
    } on PlatformException catch (e, s) {
      _log.warning('An album file of another app cannot be read', e, s);
      return _tell((texts) => texts.albumRefused(file.name));
    }
    if (!_screen().mounted) return;
    await _views.choose(_screen(), filter, title: p.basenameWithoutExtension(file.name), order: order);
  }

  static ({double latitude, double longitude, double zoom}) _middleOf(PhotoArea area) {
    // About the size of the map on a phone.
    final MapCamera(:latitude, :longitude, :zoom) = MapCamera.showing(area, width: 360, height: 480);
    return (latitude: latitude, longitude: longitude, zoom: zoom);
  }

  Future<void> _showPlace(GeoLink place) async {
    switch (place) {
      case GeoPosition(:final latitude, :final longitude, :final zoom, :final name):
        await _views.showPosition(_screen(), (latitude, longitude), zoom: zoom, name: name);
      case GeoSearch(:final text):
        await _services.places.prepareSearch();
        final hit = (await _services.places.search(text, limit: 1)).firstOrNull;
        if (!_screen().mounted) return;
        if (hit == null) return _tell((texts) => texts.placeUnknown(text));
        final (:latitude, :longitude, :zoom) = _middleOf(hit.area);
        await _views.showPosition(_screen(), (latitude, longitude), zoom: zoom, name: text);
    }
  }
}
