import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/photo_tasks.dart';
import 'package:simplyphoto/app/remembered_folder.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/albums/destination_screen.dart';
import 'package:simplyphoto/features/editor/properties_screen.dart';
import 'package:simplyphoto/features/tags/tag_picker_controller.dart';
import 'package:simplyphoto/features/tags/tag_picker_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/album_questions.dart';
import 'package:simplyphoto/shared/copy_or_move.dart';
import 'package:simplyphoto/shared/filter_text.dart';
import 'package:simplyphoto/shared/folder_changes.dart';
import 'package:simplyphoto/shared/folder_commands.dart';
import 'package:simplyphoto/shared/name_dialog.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/photo_views.dart';
import 'package:simplyphoto/shared/task_queue.dart';

/// [PhotoCommands] of the app: puts the editors, the long tasks and their messages together.
class AppPhotoCommands implements PhotoCommands {
  /// Creates the commands.
  AppPhotoCommands({
    required this.services,
    required this.askForFiles,
    required this.screen,
    required this.onSettings,
    required this.onAbout,
    required this.onHidden,
    required this._views,
  });

  static final _log = Logger('AppPhotoCommands');

  /// Searching a photo with a date for an example must not take long.
  static const _examplesTried = 20;

  /// The services of the app.
  final AppServices services;

  /// Returns whether files may be changed.
  final Future<bool> Function() askForFiles;

  /// The main screen. A dialog opens from there when the screen that started a task is gone.
  final BuildContext Function() screen;

  /// Opens the settings.
  final VoidCallback onSettings;

  /// Opens "About".
  final VoidCallback onAbout;

  /// Called after photos were deleted or moved into a hidden folder.
  final Future<void> Function() onHidden;

  /// Made later than this, as they need each other.
  final AppPhotoViews Function() _views;

  PhotoRepository get _photos => services.photos;
  late final _tasks = PhotoTasks(services: services, askForFiles: askForFiles, screen: screen);

  @override
  bool get isTelling => _tasks.isTelling;

  @override
  Future<bool> share(BuildContext context, List<PhotoId> ids) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    if (ids.isEmpty) return false;
    try {
      final incomplete = await _photos.incompleteCount(ids);
      if (incomplete > 0) {
        if (!context.mounted || !await _shareIncomplete(context, incomplete, ids.length)) return false;
      }
      await services.actions.share(await _photos.addressesOf(ids));
      return true;
    } on TooManyToShare catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(texts.tooManyToShare(e.possible))));
      return false;
    } on PhotoUnavailable catch (e, s) {
      _log.warning('A photo could not be shared', e, s);
    } on PlatformException catch (e, s) {
      _log.warning('Photos could not be shared: ${e.code}', e, s);
    }
    messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
    return false;
  }

  /// Says that the entered data of [count] among [total] photos stays here. Returns whether to share them so (BAK-18).
  static Future<bool> _shareIncomplete(BuildContext context, int count, int total) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) {
          final texts = AppLocalizations.of(context);
          return AlertDialog(
            title: Text(texts.notSharedTitle),
            content: SingleChildScrollView(child: Text(total == 1 ? texts.notShared : texts.notSharedSome(count))),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.share)),
            ],
          );
        },
      ) ??
      false;

  @override
  Future<bool> toggleFavourite(BuildContext context, List<PhotoId> ids) async {
    if (ids.isEmpty) return false;
    final stars = services.stars;
    final isFavourite = !ids.every((id) => stars.of(id).isFavourite);
    final change = isFavourite
        ? const MetadataChange(addedTags: [favoriteTag])
        : const MetadataChange(removedTags: [favoriteTag]);
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    // The star changes at once, and back if it is not saved (GAL-12).
    final begun = Completer<bool>();
    unawaited(
      stars
          .showWhile(
            ids,
            () => _change(context, ids, change, onBegun: begun.complete, isStar: true),
            isFavourite: isFavourite,
          )
          .onError((Object e, StackTrace s) {
            _log.severe('A star could not be saved', e, s);
            if (!begun.isCompleted) begun.complete(false);
            messenger.showSnackBar(SnackBar(content: Text(texts.starNotSaved(texts.failureOther))));
            return null;
          }),
    );
    return begun.future;
  }

  @override
  Future<bool> setTags(BuildContext context, List<PhotoId> ids) async {
    if (ids.isEmpty) return false;
    final texts = AppLocalizations.of(context);
    final others = await _photos.libraryOnlyCount(ids);
    if (!context.mounted) return false;
    final chosen = await _open<TagChoice>(
      context,
      (context) => TagPickerScreen.forPhotos(
        photos: _photos,
        list: services.tagList,
        changeEverywhere: _changeTagEverywhere,
        onShowIn: _showIn,
        ids: ids,
        note: _noteFor(others, ids.length, texts),
      ),
    );
    if (chosen == null || !context.mounted) return false;
    final change = MetadataChange(addedTags: chosen.added, removedTags: chosen.removed);
    return change.isEmpty || await _begin(context, ids, change);
  }

  @override
  Future<bool> editProperties(BuildContext context, List<PhotoId> ids) async {
    if (ids.isEmpty) return false;
    final texts = AppLocalizations.of(context);
    final PhotoDetails? first;
    PhotoDetails? example;
    final int others;
    try {
      first = await _photos.details(ids.first);
      others = await _photos.libraryOnlyCount(ids);
      for (final id in ids.skip(1).take(_examplesTried)) {
        final details = await _photos.details(id);
        if (details?.taken == null) continue;
        example = details;
        break;
      }
    } on Exception catch (e, s) {
      _log.severe('The properties of a photo could not be read', e, s);
      if (context.mounted) _say(context, texts.detailsFailed);
      return false;
    }
    if (!context.mounted) return false;
    if (first == null) {
      _say(context, texts.detailsFailed);
      return false;
    }
    final change = await _open<MetadataChange>(
      context,
      (context) => PropertiesScreen(
        first: first ?? (throw StateError('checked above')),
        count: ids.length,
        example: example,
        note: _noteFor(others, ids.length, texts),
        onSettings: onSettings,
        onAbout: onAbout,
        histories: services.histories,
        pickTag: pickTag,
        pickOnMap: (context, position) => _views().pickPosition(context, position: position, edited: ids),
        pickFromPhoto: _views().pickPositionOfPhoto,
        pickTags: (context, tags) => _open<TagChoice>(
          context,
          (context) => TagPickerScreen.forText(
            photos: _photos,
            list: services.tagList,
            changeEverywhere: _changeTagEverywhere,
            onShowIn: _showIn,
            current: tags,
          ),
        ),
      ),
    );
    if (change == null) return false;
    // The next photo may have been taken there too (EDT-9).
    if (change.position?.place case final place?) {
      final memory = await services.mapMemory.read();
      await services.mapMemory.write(memory.using(place));
    }
    if (!context.mounted) return false;
    return _begin(context, ids, change);
  }

  Future<void> _showIn(BuildContext context, PhotoFilter filter) =>
      _views().choose(context, filter, title: describeFilter(filter, AppLocalizations.of(context)));

  @override
  Future<void> showInMap(BuildContext context, List<PhotoId> ids) =>
      _views().open(context, PhotoScreen.map, ChosenPhotos.of(ids), title: '');

  /// Lets the user choose one tag (TAG-17).
  Future<String?> pickTag(BuildContext context) => _open<String>(
    context,
    (context) => TagPickerScreen.single(
      photos: _photos,
      list: services.tagList,
      changeEverywhere: _changeTagEverywhere,
      onShowIn: _showIn,
    ),
  );

  /// Says that the change of [others] among [total] photos stays in the library (EDT-14).
  static String? _noteFor(int others, int total, AppLocalizations texts) => switch (others) {
    0 => null,
    _ when total == 1 => texts.libraryOnly,
    _ => texts.libraryOnlySome(others),
  };

  static Future<T?> _open<T>(BuildContext context, WidgetBuilder builder) async {
    final result = await Navigator.of(context).push<Object?>(MaterialPageRoute(builder: builder));
    return result is T ? result : null;
  }

  static void _say(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _changeTagEverywhere(
    BuildContext context,
    List<PhotoId> ids, {
    required List<String> from,
    required String? to,
  }) => _begin(context, ids, MetadataChange(addedTags: [?to], removedTags: from));

  /// Begins a change that goes on by itself. Returns whether it was begun.
  Future<bool> _begin(BuildContext context, List<PhotoId> ids, MetadataChange change) => _tasks.begin(
    context,
    ids,
    title: AppLocalizations.of(context).changingPhotos,
    everyFormat: false,
    work: _workOf(ids, change),
    message: _changeMessage(AppLocalizations.of(context), isStar: false),
  );

  /// Checks, changes and reports. Calls [onBegun] as soon as it is clear whether anything is changed.
  Future<ChangeReport?> _change(
    BuildContext context,
    List<PhotoId> ids,
    MetadataChange change, {
    required ValueChanged<bool> onBegun,
    required bool isStar,
  }) => _tasks.run(
    context,
    ids,
    title: AppLocalizations.of(context).changingPhotos,
    everyFormat: false,
    onBegun: onBegun,
    work: _workOf(ids, change),
    message: _changeMessage(AppLocalizations.of(context), isStar: isStar),
  );

  TaskWork _workOf(List<PhotoId> ids, MetadataChange change) =>
      ({required onProgress, required isCancelled}) =>
          _photos.changeMetadata(ids, change, onProgress: onProgress, isCancelled: isCancelled);

  static String? Function(ChangeReport report) _changeMessage(AppLocalizations texts, {required bool isStar}) =>
      (report) => switch (report) {
        // The changed star or tag of one photo speaks for itself.
        ChangeReport(total: 1, failures: []) => null,
        ChangeReport(total: 1, failures: [final only]) when isStar => texts.starNotSaved(
          failureText(only.reason, texts),
        ),
        _ => _messageOf(report, texts, all: texts.photosChanged, some: texts.photosChangedOf),
      };

  /// The menus of folders in the pickers (13.2).
  FolderCommands get folderCommands => FolderCommands(
    photos: _photos,
    changes: FolderChanges(photos: _photos, settings: services.appSettings),
    actions: services.actions,
    photoCommands: this,
    askForFiles: askForFiles,
    onShowIn: (context, filter) =>
        _views().choose(context, filter, title: describeFilter(filter, AppLocalizations.of(context))),
  );

  /// "18 of 20 photos moved" (OPS-14). For a single photo the reason of the failure.
  static String _messageOf(
    ChangeReport report,
    AppLocalizations texts, {
    required String Function(int count) all,
    required String Function(int done, int total) some,
  }) => switch (report) {
    ChangeReport(total: 1, failures: [final only]) => failureText(only.reason, texts),
    ChangeReport(:final done, :final total) => done == total ? all(done) : some(done, total),
  };

  @override
  Future<bool> copy(BuildContext context, List<PhotoId> ids) => _transfer(context, ids, isCopy: true);

  @override
  Future<bool> move(BuildContext context, List<PhotoId> ids) => _transfer(context, ids, isCopy: false);

  /// Asks for the folder photos or [albums] are copied or moved to. `null` if there is none.
  Future<PhotoFolder?> _askDestination(
    BuildContext context, {
    required bool isCopy,
    List<PhotoFolder> albums = const [],
  }) async {
    final texts = AppLocalizations.of(context);
    if (!await _mayChangeFiles(context) || !context.mounted) return null;
    final remembered = RememberedFolder(services.settings, 'files.destination');
    final last = await remembered.readChosen();
    if (!context.mounted) return null;
    final folder = await _open<PhotoFolder>(
      context,
      (context) => DestinationScreen(
        photos: _photos,
        settings: services.appSettings,
        title: isCopy ? texts.copyDestination : texts.moveDestination,
        last: last,
        albums: albums,
      ),
    );
    if (folder != null) await remembered.write(folder);
    return folder;
  }

  static String _nameOf(PhotoFolder folder, AppLocalizations texts) =>
      folder.path.isEmpty ? texts.internalStorage : folder.path.split('/').last;

  @override
  Future<bool> transferAlbums(BuildContext context, List<Album> albums, FolderTransfer kind) async {
    final isCopy = kind == FolderTransfer.copy;
    final texts = AppLocalizations.of(context);
    // What lies in another chosen folder goes with it.
    final chosen = [
      for (final album in albums)
        if (album.id case FolderAlbumId(:final folder)) folder,
    ];
    final folders = [
      for (final folder in chosen)
        if (!chosen.any((other) => other.key != folder.key && isFolderIn(folder, other))) folder,
    ];
    if (folders.isEmpty) return false;
    final parent = await _askDestination(context, isCopy: isCopy, albums: folders);
    if (parent == null || !context.mounted) return false;
    final whole = [
      for (final folder in folders)
        if (!isCopy && folder.volume == parent.volume) folder,
    ];
    final changes = FolderChanges(photos: _photos, settings: services.appSettings);
    try {
      for (final folder in whole) {
        await changes.moveInto(parent, folder);
      }
    } on FolderException catch (e, s) {
      _log.warning('An album could not be moved', e, s);
      if (context.mounted) _say(context, texts.folderFailed);
      return false;
    }
    if (!context.mounted) return true;
    final name = _nameOf(parent, texts);
    if (whole.length == folders.length) {
      _say(context, texts.albumsMoved(whole.length, name));
      return true;
    }
    return _transferPhotosOf(context, folders.where((folder) => !whole.contains(folder)), parent, isCopy: isCopy);
  }

  /// Copies [folders] with their subfolders into [parent], photo by photo, or moves them so to another storage.
  Future<bool> _transferPhotosOf(
    BuildContext context,
    Iterable<PhotoFolder> folders,
    PhotoFolder parent, {
    required bool isCopy,
  }) async {
    final texts = AppLocalizations.of(context);
    final parts = <(PhotoFolder from, PhotoFolder to, List<PhotoId> ids)>[];
    final places = <PhotoFolder>[];
    try {
      final known = await _photos.folders();
      for (final folder in folders) {
        final place = await _photos.freePlaceIn(parent, folder, planned: places);
        places.add(place);
        for (final below in known.where((other) => isFolderIn(other, folder))) {
          final list = await _photos.photos(AlbumPhotos(FolderAlbumId(below)), SortOrder.initial);
          parts.add((below, movedFolder(below, from: folder, to: place), [for (final id in list.ids) PhotoId(id)]));
        }
      }
    } on Exception catch (e, s) {
      _log.severe('The photos of an album could not be read', e, s);
      if (context.mounted) _say(context, texts.folderFailed);
      return false;
    }
    if (!context.mounted) return false;
    final ids = [for (final (_, _, ids) in parts) ...ids];
    if (ids.isEmpty) {
      _say(context, texts.nothingToShow);
      return false;
    }
    return _tasks.begin(
      context,
      ids,
      title: isCopy ? texts.copyingPhotos : texts.movingPhotos,
      everyFormat: !isCopy,
      work: ({required onProgress, required isCancelled}) async {
        var (before, done) = (0, 0);
        final failures = <PhotoFailure>[];
        for (final (_, to, ids) in parts) {
          if (isCancelled()) break;
          void progress(int count) => onProgress(before + count);
          final report = isCopy
              ? await _photos.copyPhotos(ids, to, onProgress: progress, isCancelled: isCancelled)
              : await _photos.movePhotos(ids, to, onProgress: progress, isCancelled: isCancelled);
          before += ids.length;
          done += report.done;
          failures.addAll(report.failures);
        }
        return ChangeReport(done: done, total: ids.length, failures: failures);
      },
      after: isCopy ? null : (report) => _removeEmptied([for (final (from, _, _) in parts) from]),
      message: _transferMessage(texts, _nameOf(parent, texts), isCopy: isCopy),
    );
  }

  /// Removes the folders all photos were moved out of. One with other files stays.
  Future<void> _removeEmptied(List<PhotoFolder> folders) async {
    for (final folder in [...folders]..sort((a, b) => b.path.length.compareTo(a.path.length))) {
      try {
        await _photos.removeEmptyFolder(folder);
      } on FolderException catch (e, s) {
        // Its photos are where the user wants them.
        _log.warning('An emptied folder could not be removed', e, s);
      }
    }
  }

  static String? Function(ChangeReport report) _transferMessage(
    AppLocalizations texts,
    String name, {
    required bool isCopy,
  }) =>
      (report) => _messageOf(
        report,
        texts,
        all: (count) => isCopy ? texts.photosCopied(count, name) : texts.photosMoved(count, name),
        some: isCopy ? texts.photosCopiedOf : texts.photosMovedOf,
      );

  Future<bool> _transfer(BuildContext context, List<PhotoId> ids, {required bool isCopy}) async {
    if (ids.isEmpty) return false;
    final texts = AppLocalizations.of(context);
    final folder = await _askDestination(context, isCopy: isCopy);
    if (folder == null || !context.mounted) return false;
    return _tasks.begin(
      context,
      ids,
      title: isCopy ? texts.copyingPhotos : texts.movingPhotos,
      // Copying does not touch the originals.
      everyFormat: !isCopy,
      work: ({required onProgress, required isCancelled}) => isCopy
          ? _photos.copyPhotos(ids, folder, onProgress: onProgress, isCancelled: isCancelled)
          : _photos.movePhotos(ids, folder, onProgress: onProgress, isCancelled: isCancelled),
      message: _transferMessage(texts, _nameOf(folder, texts), isCopy: isCopy),
    );
  }

  Future<bool> _mayChangeFiles(BuildContext context) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    final isAllowed = await askForFiles();
    if (!isAllowed) messenger.showSnackBar(SnackBar(content: Text(texts.needsFiles)));
    return isAllowed;
  }

  @override
  Future<bool> removeFromPerson(BuildContext context, int person, List<PhotoId> ids) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    Future<bool> run(Future<void> Function() change) async {
      try {
        await change();
        return true;
      } on Exception catch (e, s) {
        _log.severe('The photos of a person could not be changed', e, s);
        messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
        return false;
      }
    }

    final people = _photos.people;
    if (!await run(() => people.remove(person, ids))) return false;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(texts.photosNotPerson(ids.length)),
          duration: const Duration(seconds: 6),
          persist: false,
          action: SnackBarAction(label: texts.undo, onPressed: () => unawaited(run(() => people.putBack(person, ids)))),
        ),
      );
    return true;
  }

  @override
  Future<bool> useAsMainFace(BuildContext context, int person, PhotoId id) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    var isDone = false;
    try {
      await _photos.people.setMainFace(person, id);
      isDone = true;
    } on Exception catch (e, s) {
      _log.severe('The face of a person could not be chosen', e, s);
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(isDone ? texts.mainFaceSet : texts.actionFailed)));
    return isDone;
  }

  @override
  Future<bool> rename(BuildContext context, PhotoId id) async {
    final texts = AppLocalizations.of(context);
    if (!await _mayChangeFiles(context)) return false;
    final details = await _photos.details(id);
    if (!context.mounted) return false;
    if (details == null) {
      _say(context, texts.detailsFailed);
      return false;
    }
    final name = details.name;
    final end = name.lastIndexOf('.');
    final length = end <= 0 ? name.length : end;
    await showNameDialog(
      context,
      title: texts.rename,
      action: texts.rename,
      initial: name.substring(0, length),
      suffix: name.substring(length),
      submit: (text) => _photos.renamePhoto(id, text),
    );
    return true;
  }

  @override
  Future<bool> delete(BuildContext context, List<PhotoId> ids, {AlbumRemoval? album}) async {
    if (ids.isEmpty) return false;
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    final what = await _videosAmong(ids, texts);
    if (!context.mounted) return false;
    // Whoever deletes an album was asked about that (COL-12, ALB-10).
    if (album == null) {
      final agreed = await askWhether(
        context,
        title: what == null ? texts.deletePhotosQuestion(ids.length) : texts.deleteWhat(what),
        action: texts.delete,
        text: what == null ? texts.deletePhotosText(ids.length) : texts.deleteWhatText,
      );
      if (!agreed || !context.mounted) return false;
    }
    return _tasks.begin(
      context,
      ids,
      title: texts.deletingPhotos,
      work: ({required onProgress, required isCancelled}) =>
          _photos.deletePhotos(ids, onProgress: onProgress, isCancelled: isCancelled),
      message: (report) => _messageOf(
        report,
        texts,
        all: what == null ? texts.photosDeleted : (_) => texts.movedToBin(what),
        some: texts.photosDeletedOf,
      ),
      // An album whose photos are still there is still needed.
      after: (report) async {
        await onHidden();
        if (report.done != report.total) return;
        try {
          await album?.remove();
        } on FolderException catch (e, s) {
          // The photos are deleted, which can still be undone.
          _log.warning('An album could not be removed after its photos', e, s);
        }
      },
      undo: () async {
        await _restore(messenger, texts, ids);
        await album?.undo();
      },
    );
  }

  /// Names what [ids] are, such as "5 photos and 2 videos", so that videos are not called photos. `null` if all of them
  /// are photos (OPS-9).
  Future<String?> _videosAmong(List<PhotoId> ids, AppLocalizations texts) async {
    final videos = await _photos.countVideos(ids);
    if (videos == 0) return null;
    final names = texts.countVideos(videos);
    return videos == ids.length ? names : texts.photosAndVideos(texts.countPhotos(ids.length - videos), names);
  }

  Future<void> _restore(ScaffoldMessengerState messenger, AppLocalizations texts, List<PhotoId> ids) async {
    // Photos that could not be deleted are where they were.
    final binned = await _photos.binExpiries();
    final deleted = ids.where(binned.containsKey).toList();
    final what = await _videosAmong(deleted, texts);
    await _tasks.repeat(
      messenger,
      texts,
      deleted,
      title: texts.restoringPhotos,
      work: ({required onProgress, required isCancelled}) =>
          _photos.restorePhotos(deleted, onProgress: onProgress, isCancelled: isCancelled),
      message: (report) => _messageOf(
        report,
        texts,
        all: what == null ? texts.photosRestored : (_) => texts.restoredWhat(what),
        some: texts.photosRestoredOf,
      ),
    );
  }

  @override
  Future<bool> restore(BuildContext context, List<PhotoId> ids) async {
    if (ids.isEmpty) return false;
    final texts = AppLocalizations.of(context);
    final what = await _videosAmong(ids, texts);
    if (!context.mounted) return false;
    return _tasks.begin(
      context,
      ids,
      title: texts.restoringPhotos,
      // The files in the bin are not what the check looks for.
      everyFormat: false,
      work: ({required onProgress, required isCancelled}) =>
          _photos.restorePhotos(ids, onProgress: onProgress, isCancelled: isCancelled),
      message: (report) => _messageOf(
        report,
        texts,
        all: what == null ? texts.photosRestored : (_) => texts.restoredWhat(what),
        some: texts.photosRestoredOf,
      ),
    );
  }

  @override
  Future<bool> erase(BuildContext context, List<PhotoId> ids) async {
    if (ids.isEmpty) return false;
    final texts = AppLocalizations.of(context);
    final what = await _videosAmong(ids, texts);
    if (!context.mounted) return false;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(what == null ? texts.eraseQuestion(ids.length) : texts.eraseWhat(what)),
        content: Text(texts.eraseText),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.deleteForGood)),
        ],
      ),
    );
    if (!(agreed ?? false) || !context.mounted) return false;
    return _tasks.begin(
      context,
      ids,
      title: texts.erasingPhotos,
      everyFormat: false,
      work: ({required onProgress, required isCancelled}) =>
          _photos.erasePhotos(ids, onProgress: onProgress, isCancelled: isCancelled),
      message: (report) => _messageOf(
        report,
        texts,
        all: what == null ? texts.photosErased : (_) => texts.erasedWhat(what),
        some: texts.photosErasedOf,
      ),
    );
  }
}
