import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app_photo_commands.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/filter/day_tree_screen.dart';
import 'package:simplyphoto/features/filter/filter_screen.dart';
import 'package:simplyphoto/features/folders/place_picker_screen.dart';
import 'package:simplyphoto/features/folders/save_album_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/filter_text.dart';

/// Puts the filter screen, its pickers and saving as an album together.
class FilterScreens {
  /// Creates it.
  const FilterScreens({
    required this.services,
    required this.commands,
    required this.askForFiles,
    required this.onSettings,
  });

  static final _log = Logger('FilterScreens');
  static const _folderKey = 'savedAlbums.folder';
  static const _camera = PhotoFolder(volume: 'primary', path: 'DCIM/Camera', count: 0);
  static const _longestName = 60;

  /// The services of the app.
  final AppServices services;

  /// Has the tag picker.
  final AppPhotoCommands commands;

  /// Returns whether files may be written.
  final Future<bool> Function() askForFiles;

  /// Opens the settings.
  final VoidCallback onSettings;

  static Future<T?> _open<T>(BuildContext context, Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<T>(builder: (context) => screen));

  /// Lets the user change [filter]. Returns `null` if the user went back. A saved album keeps [order].
  Future<PhotoFilter?> edit(BuildContext context, PhotoFilter filter, {required Future<SortOrder> Function() order}) =>
      _open(
        context,
        FilterScreen(
          photos: services.photos,
          histories: services.histories,
          showsVideos: services.appSettings.library.showVideos,
          initial: filter,
          pickPlace: _pickPlace,
          pickDays: (context, {required byTaken}) =>
              _open(context, DayTreeScreen(photos: services.photos, byTaken: byTaken)),
          pickTag: commands.pickTag,
          onSave: (context, filter) => _save(context, filter, order),
          onSettings: onSettings,
        ),
      );

  Future<PlaceChoice?> _pickPlace(BuildContext context) async =>
      switch (await _open<PickedPlace>(context, PlacePickerScreen(photos: services.photos))) {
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
    final (order, folder) = await (readOrder(), _lastFolder()).wait;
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
          await services.settings.write(_folderKey, '${folder.volume}:${folder.path}');
        },
      ),
    );
    if (saved != null) messenger.showSnackBar(SnackBar(content: Text(texts.albumSaved(saved))));
  }

  /// The folder of the last album, otherwise that of the camera (ALB-1).
  Future<PhotoFolder> _lastFolder() async {
    final text = await services.settings.read(_folderKey);
    if (text == null) return _camera;
    final at = text.indexOf(':');
    if (at <= 0) {
      _log.warning('The remembered folder of the last album is damaged and is not used');
      return _camera;
    }
    return PhotoFolder(volume: text.substring(0, at), path: text.substring(at + 1), count: 0);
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
