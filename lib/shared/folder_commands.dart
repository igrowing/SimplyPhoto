import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/album_questions.dart';
import 'package:simplyphoto/shared/folder_changes.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/name_dialog.dart';
import 'package:simplyphoto/shared/photo_commands.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// The menus of a folder and of a saved album in the folder pickers (13.2).
class FolderCommands {
  /// Creates it.
  const FolderCommands({
    required this.photos,
    required this.changes,
    required this.actions,
    required this.photoCommands,
    required this.askForFiles,
    required this.onShowIn,
  });

  static final _log = Logger('FolderCommands');

  /// The library.
  final PhotoRepository photos;

  /// Changes folders and albums.
  final FolderChanges changes;

  /// Opens the file manager.
  final PhotoActions actions;

  /// Deletes the photos of a saved album.
  final PhotoCommands photoCommands;

  /// Whether files may be changed. Asks the user if not.
  final Future<bool> Function() askForFiles;

  /// Shows photos in another view (13.5).
  final Future<void> Function(BuildContext context, PhotoFilter filter) onShowIn;

  /// Opens the menu of [folder], called [name] on the screen. [mark] tells whether it hides its photos.
  ///
  /// Returns the folder, with its new name if it has one, or `null` if nothing was changed.
  Future<PhotoFolder?> openFolderMenu(
    BuildContext context,
    PhotoFolder folder, {
    required String name,
    required PhotoFilter filter,
    FolderMark mark = FolderMark.visible,
  }) async {
    if (PinnedScope.read(context)?.value ?? false) return null;
    final texts = AppLocalizations.of(context);
    final hasFileManager = await _hasFileManager();
    if (!context.mounted) return null;
    PhotoFolder? changed;
    final command = await showMenuSheet<AsyncCallback>(
      context,
      title: name,
      children: [
        _MenuItem(Icons.copy_outlined, texts.copyPath, () => _copyPath(context, folder)),
        _MenuItem(
          Icons.drive_file_rename_outline,
          texts.rename,
          canRenameFolder(folder) ? () async => changed = await _rename(context, folder) : null,
        ),
        if (mark == FolderMark.hides)
          _MenuItem(Icons.visibility_outlined, texts.showAgain, () async {
            if (!await _mayChangeFiles(context)) return;
            await changes.showAgain(folder);
            changed = folder;
          })
        else if (canHideFromAllApps(folder))
          _MenuItem(
            Icons.phonelink_erase_outlined,
            texts.hideFromAll,
            // As in the Albums tab (COL-14).
            messengerOf(folder.path) != null ? null : () async => changed = await _hide(context, folder),
          ),
        // Hidden photos cannot be shown anywhere.
        _MenuItem(Icons.open_in_new, texts.showIn, mark == FolderMark.visible ? () => onShowIn(context, filter) : null),
        if (hasFileManager) _MenuItem(Icons.folder_open_outlined, texts.openFolder, () => _open(context, folder)),
      ],
    );
    if (command == null || !context.mounted) return null;
    await _run(context, command);
    return changed;
  }

  /// Opens the menu of a saved [album]. Returns whether it was deleted.
  Future<bool> openSavedMenu(BuildContext context, SavedAlbum album) async {
    if (PinnedScope.read(context)?.value ?? false) return false;
    final texts = AppLocalizations.of(context);
    var isDeleted = false;
    final command = await showMenuSheet<AsyncCallback>(
      context,
      title: album.id.name,
      children: [
        _MenuItem(Icons.open_in_new, texts.showIn, () => onShowIn(context, album.filter)),
        _MenuItem(
          Icons.delete_outline,
          texts.deleteAlbumCommand,
          () async => isDeleted = await deleteSavedAlbum(
            context,
            album,
            changes: changes,
            photos: photos,
            commands: photoCommands,
            mayChangeFiles: () => _mayChangeFiles(context),
          ),
        ),
      ],
    );
    if (command == null || !context.mounted) return false;
    await _run(context, command);
    return isDeleted;
  }

  static Future<void> _run(BuildContext context, AsyncCallback command) async {
    try {
      await command();
    } on FolderException {
      if (context.mounted) _tell(context, AppLocalizations.of(context).folderFailed);
    }
  }

  static void _tell(BuildContext context, String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _hasFileManager() async {
    try {
      return await actions.hasFileManager();
    } on PlatformException catch (e, s) {
      _log.severe('Looking for a file manager failed', e, s);
      return false;
    }
  }

  Future<bool> _mayChangeFiles(BuildContext context) async {
    final isAllowed = await askForFiles();
    if (!context.mounted) return false;
    if (!isAllowed) _tell(context, AppLocalizations.of(context).needsFiles);
    return isAllowed;
  }

  Future<void> _copyPath(BuildContext context, PhotoFolder folder) async {
    final path = await photos.pathOf(folder);
    await Clipboard.setData(ClipboardData(text: path));
    if (context.mounted) _tell(context, AppLocalizations.of(context).copied);
  }

  Future<PhotoFolder?> _rename(BuildContext context, PhotoFolder folder) async {
    if (!await _mayChangeFiles(context) || !context.mounted) return null;
    final texts = AppLocalizations.of(context);
    PhotoFolder? renamed;
    await showNameDialog(
      context,
      title: texts.rename,
      action: texts.rename,
      initial: folder.path.split('/').last,
      submit: (text) async => renamed = await changes.rename(folder, text),
    );
    return renamed;
  }

  Future<PhotoFolder?> _hide(BuildContext context, PhotoFolder folder) async {
    final below = [
      for (final other in await photos.folders())
        if (other.key != folder.key && isFolderIn(other, folder)) other.path.split('/').last,
    ];
    if (!context.mounted || !await askToHideFromAll(context, below: below)) return null;
    if (!context.mounted || !await _mayChangeFiles(context)) return null;
    await changes.hideFromAll(folder);
    return folder;
  }

  Future<void> _open(BuildContext context, PhotoFolder folder) async {
    var isOpened = false;
    try {
      isOpened = await actions.openFolder(folder);
    } on PlatformException catch (e, s) {
      _log.severe('The file manager could not be opened', e, s);
    }
    if (!isOpened && context.mounted) _tell(context, AppLocalizations.of(context).openFolderFailed);
  }
}

/// One command of a menu, greyed out without [command]. The menu returns it.
class _MenuItem extends StatelessWidget {
  const _MenuItem(this.icon, this.text, this.command);

  final IconData icon;
  final String text;
  final AsyncCallback? command;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(text),
    enabled: command != null,
    onTap: () => Navigator.pop(context, command),
  );
}
