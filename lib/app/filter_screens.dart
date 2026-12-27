import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app_photo_commands.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/remembered_folder.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/filter/day_tree_screen.dart';
import 'package:simplyphoto/features/filter/filter_screen.dart';
import 'package:simplyphoto/features/folders/place_picker_screen.dart';
import 'package:simplyphoto/features/folders/save_album_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/filter_text.dart';
import 'package:simplyphoto/shared/photo_views.dart';

/// Puts the filter screen, its pickers and saving as an album together.
class FilterScreens {
  /// Creates it.
  const FilterScreens({
    required this.services,
    required this.commands,
    required this._views,
    required this.askForFiles,
    required this.onSettings,
    required this.onAbout,
  });

  static const _longestName = 60;

  /// The services of the app.
  final AppServices services;

  RememberedFolder get _lastFolder => RememberedFolder(services.settings, 'savedAlbums.folder');

  /// Has the tag picker.
  final AppPhotoCommands commands;

  /// Made later than this, as they need each other.
  final AppPhotoViews Function() _views;

  /// Returns whether files may be written.
  final Future<bool> Function() askForFiles;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  static Future<T?> _open<T>(BuildContext context, Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<T>(builder: (context) => screen));

  /// Lets the user change [filter]. Returns `null` if the user went back. A saved album keeps [order]. Without
  /// [hasMap] it does not offer to show the photos on a map.
  Future<PhotoFilter?> edit(
    BuildContext context,
    PhotoFilter filter, {
    required Future<SortOrder> Function() order,
    bool hasMap = true,
  }) => _open(
    context,
    FilterScreen(
      photos: services.photos,
      histories: services.histories,
      showsVideos: services.appSettings.library.showVideos,
      initial: filter,
      pickPlace: _pickPlace,
      pickDays: (context, {required byTaken}) =>
          _open(context, DayTreeScreen(photos: services.photos, byTaken: byTaken, onShowIn: _showIn)),
      pickTag: commands.pickTag,
      pickArea: _views().pickArea,
      onShowInMap: hasMap
          ? (context, filter) => unawaited(_views().open(context, PhotoScreen.map, FilteredPhotos(filter), title: ''))
          : null,
      onSave: (context, filter) => _save(context, filter, order),
      onSettings: onSettings,
      onAbout: onAbout,
    ),
  );

  Future<void> _showIn(BuildContext context, PhotoFilter filter) =>
      _views().choose(context, filter, title: describeFilter(filter, AppLocalizations.of(context)));

  Future<PlaceChoice?> _pickPlace(BuildContext context) async => switch (await _open<PickedPlace>(
    context,
    PlacePickerScreen(photos: services.photos, commands: commands.folderCommands),
  )) {
    PickedAlbum(:final album, :final name) => ChosenAlbum(album, name),
    PickedFolder(:final folder) => ChosenPath(pathCondition(folder)),
    PickedSavedAlbum(:final album) => ChosenFilter(album.filter),
    null => null,
  };

  Future<void> _save(BuildContext context, PhotoFilter filter, Future<SortOrder> Function() readOrder) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    if (!await askForFiles()) {
      messenger.showSnackBar(SnackBar(content: Text(texts.needsFiles)));
      return;
    }
    final (order, folder) = await (readOrder(), _lastFolder.read()).wait;
    final name = await _freeName(folder, describeFilter(filter, texts), texts);
    if (!context.mounted) return;
    final saved = await _open<String>(
      context,
      SaveAlbumScreen(
        photos: services.photos,
        folder: folder,
        name: name,
        onSave: (folder, name) async {
          await services.photos.saveAlbum(folder, name, filter, order);
          await _lastFolder.write(folder);
        },
      ),
    );
    if (saved != null) messenger.showSnackBar(SnackBar(content: Text(texts.albumSaved(saved))));
  }

  /// A name made of the [conditions] that no album in [folder] has yet (ALB-1).
  Future<String> _freeName(PhotoFolder folder, String conditions, AppLocalizations texts) async {
    var name = conditions.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]+'), ' ').trim();
    if (name.length > _longestName) name = String.fromCharCodes(name.runes.take(_longestName)).trim();
    if (!isAllowedFolderName(name)) name = texts.newAlbum;
    for (var number = 1; ; number++) {
      final candidate = number == 1 ? name : '$name $number';
      if (!await services.photos.hasSavedAlbum(folder, candidate)) return candidate;
    }
  }
}
