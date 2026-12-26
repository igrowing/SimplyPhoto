import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/editor/properties_screen.dart';
import 'package:simplyphoto/features/tags/tag_picker_controller.dart';
import 'package:simplyphoto/features/tags/tag_picker_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// [PhotoCommands] of the app: puts the editors, the long tasks and their messages together.
class AppPhotoCommands implements PhotoCommands {
  /// Creates the commands.
  const AppPhotoCommands({
    required this.services,
    required this.askForFiles,
    required this.screen,
    required this.onSettings,
  });

  static final _log = Logger('AppPhotoCommands');
  static const _askedKey = 'notifications.asked';

  /// From this number of files on, the user is asked for the permission to show notifications (30).
  static const _manyFiles = 20;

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

  PhotoRepository get _photos => services.photos;

  @override
  Future<bool> share(BuildContext context, List<PhotoId> ids) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    if (ids.isEmpty) return false;
    try {
      await services.actions.share([for (final id in ids) await _photos.address(id)]);
      return true;
    } on PhotoUnavailable catch (e, s) {
      _log.warning('A photo could not be shared', e, s);
    } on PlatformException catch (e, s) {
      _log.warning('Photos could not be shared: ${e.code}', e, s);
      if (ids.length > 1 && e.code.contains('Transaction')) {
        messenger.showSnackBar(SnackBar(content: Text(texts.tooManyToShare)));
        return false;
      }
    }
    messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
    return false;
  }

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
        histories: services.histories,
        pickTag: pickTag,
        pickTags: (context, tags) => _open<TagChoice>(
          context,
          (context) => TagPickerScreen.forText(
            photos: _photos,
            list: services.tagList,
            changeEverywhere: _changeTagEverywhere,
            current: tags,
          ),
        ),
      ),
    );
    if (change == null || !context.mounted) return false;
    return _begin(context, ids, change);
  }

  /// Lets the user choose one tag (TAG-17).
  Future<String?> pickTag(BuildContext context) => _open<String>(
    context,
    (context) =>
        TagPickerScreen.single(photos: _photos, list: services.tagList, changeEverywhere: _changeTagEverywhere),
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
  Future<bool> _begin(BuildContext context, List<PhotoId> ids, MetadataChange change) {
    final begun = Completer<bool>();
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    unawaited(
      _change(context, ids, change, onBegun: begun.complete).onError((Object e, StackTrace s) {
        _log.severe('Photos could not be changed', e, s);
        if (!begun.isCompleted) begun.complete(false);
        messenger.showSnackBar(SnackBar(content: Text(texts.actionFailed)));
        return null;
      }),
    );
    return begun.future;
  }

  /// Checks, changes and reports. Calls [onBegun] as soon as it is clear whether anything is changed.
  Future<ChangeReport?> _change(
    BuildContext context,
    List<PhotoId> ids,
    MetadataChange change, {
    required ValueChanged<bool> onBegun,
    bool isStar = false,
  }) async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    if (!await askForFiles()) {
      messenger.showSnackBar(SnackBar(content: Text(texts.needsFiles)));
      onBegun(false);
      return null;
    }
    // One photo is tried at once. Its failure is told in the same way.
    final blocked = ids.length == 1 ? const <PhotoFailure>[] : await _photos.checkWritable(ids);
    if (blocked.isNotEmpty) {
      if (context.mounted) {
        unawaited(showFailures(context, blocked, title: texts.notWritableTitle, text: texts.notWritableText));
      }
      onBegun(false);
      return null;
    }
    await _askForNotifications(ids.length);
    onBegun(true);
    final report = await services.tasks.run(
      text: TaskNoticeText(channel: texts.taskChannel, title: texts.changingPhotos, cancel: texts.cancel),
      progressOf: (done) => texts.progressOf(done, ids.length),
      total: ids.length,
      work: ({required onProgress, required isCancelled}) =>
          _photos.changeMetadata(ids, change, onProgress: onProgress, isCancelled: isCancelled),
    );
    _report(messenger, texts, report, isStar: isStar);
    return report;
  }

  Future<void> _askForNotifications(int files) async {
    if (files < _manyFiles || await services.settings.read(_askedKey) != null) return;
    await services.settings.write(_askedKey, 'yes');
    try {
      await services.notice.askPermission();
    } on PlatformException catch (e, s) {
      _log.warning('The permission for notifications could not be asked for: ${e.code}', e, s);
    }
  }

  void _report(ScaffoldMessengerState messenger, AppLocalizations texts, ChangeReport report, {required bool isStar}) {
    final ChangeReport(:done, :total, :failures) = report;
    // The changed star or tag of one photo speaks for itself.
    if (total == 1 && failures.isEmpty) return;
    final message = switch (failures) {
      [final only] when total == 1 && isStar => texts.starNotSaved(failureText(only.reason, texts)),
      [final only] when total == 1 => failureText(only.reason, texts),
      _ when done == total => texts.photosChanged(done),
      _ => texts.photosChangedOf(done, total),
    };
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        // A reason can be long, and its list must not vanish before it is opened.
        duration: Duration(seconds: failures.isEmpty ? 4 : 10),
        persist: false,
        action: failures.isEmpty
            ? null
            : SnackBarAction(
                label: texts.showFailures,
                onPressed: () {
                  final context = screen();
                  if (context.mounted) unawaited(showFailures(context, failures, title: texts.failuresTitle));
                },
              ),
      ),
    );
  }
}

/// Why a photo could not be changed, for the user.
String failureText(FailureReason reason, AppLocalizations texts) => switch (reason) {
  FailureReason.protected => texts.failureProtected,
  FailureReason.missing => texts.failureMissing,
  FailureReason.damaged => texts.failureDamaged,
  FailureReason.full => texts.failureFull,
  FailureReason.changed => texts.failureChanged,
  FailureReason.other => texts.failureOther,
};

/// Lists photos that could not be changed, with the reasons (OPS-14, OPS-15).
Future<void> showFailures(BuildContext context, List<PhotoFailure> failures, {required String title, String? text}) =>
    showDialog<void>(
      context: context,
      builder: (context) {
        final texts = AppLocalizations.of(context);
        return AlertDialog(
          title: Text(title),
          contentPadding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
          content: SizedBox(
            width: 480,
            child: CustomScrollView(
              shrinkWrap: true,
              slivers: [
                if (text != null)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    sliver: SliverToBoxAdapter(child: Text(text)),
                  ),
                SliverList.builder(
                  itemCount: failures.length,
                  itemBuilder: (context, index) => ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    title: Text(failures[index].name, textDirection: TextDirection.ltr),
                    subtitle: Text(failureText(failures[index].reason, texts)),
                  ),
                ),
              ],
            ),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(texts.ok))],
        );
      },
    );
