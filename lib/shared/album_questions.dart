import 'package:flutter/material.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/folder_changes.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// Asks whether to do [action]. Returns `false` if the user does not want it.
Future<bool> askWhether(BuildContext context, {required String title, required String action, String? text}) async {
  final texts = AppLocalizations.of(context);
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: text == null ? null : SingleChildScrollView(child: Text(text)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  );
  return agreed ?? false;
}

/// Asks before a folder is hidden from all apps. The albums called [below] vanish with it (COL-23).
Future<bool> askToHideFromAll(BuildContext context, {required List<String> below}) {
  final texts = AppLocalizations.of(context);
  return askWhether(
    context,
    title: texts.hideFromAll,
    action: texts.hide,
    text: [if (below.isNotEmpty) texts.hideAlsoAlbums(below.join(', ')), texts.hideFromAllText].join('\n\n'),
  );
}

/// Deletes a saved [album] after asking whether its photos go too (ALB-10). Throws a [FolderException].
///
/// Returns `false` if the user gave up.
Future<bool> deleteSavedAlbum(
  BuildContext context,
  SavedAlbum album, {
  required FolderChanges changes,
  required PhotoRepository photos,
  required PhotoCommands commands,
  required Future<bool> Function() mayChangeFiles,
}) async {
  final texts = AppLocalizations.of(context);
  final id = album.id;
  final content = await photos.photos(FilteredPhotos(album.filter), SortOrder.initial);
  if (!context.mounted) return false;
  final bool? withContent;
  if (content.isEmpty) {
    final agreed = await askWhether(
      context,
      title: texts.deleteSavedAlbum(id.name),
      action: texts.delete,
      text: texts.deleteSavedAlbumText,
    );
    withContent = agreed ? false : null;
  } else {
    withContent = await _askForContent(context, id.name, content);
  }
  if (withContent == null || !await mayChangeFiles() || !context.mounted) return false;
  if (withContent) {
    return commands.delete(context, [
      for (final photo in content.ids) PhotoId(photo),
    ], album: changes.removalOfSaved(album));
  }
  await changes.deleteSaved(id);
  return true;
}

/// Whether the photos a saved album shows are deleted with it. `null` if nothing is deleted.
Future<bool?> _askForContent(BuildContext context, String name, PhotoList photos) {
  final texts = AppLocalizations.of(context);
  final videos = photos.kinds.where((kind) => kind == PhotoKind.video.index).length;
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(texts.deleteContent),
      content: SingleChildScrollView(
        child: Text(
          texts.deleteContentText(name, texts.countPhotos(photos.length - videos), texts.countVideos(videos)),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(texts.cancel)),
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.answerNo)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.answerYes)),
      ],
    ),
  );
}
