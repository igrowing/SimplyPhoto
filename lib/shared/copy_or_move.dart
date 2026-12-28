import 'package:flutter/material.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';

/// How photos or albums get into another folder.
enum FolderTransfer {
  /// The originals stay.
  copy,

  /// The originals go.
  move,
}

/// Icon of the button that copies or moves.
const copyOrMoveIcon = Icons.drive_file_move_outlined;

/// Asks what the button "Copy/Move" is to do (SEL-7, COL-24). `null` if nothing. Without [canMove] or [canCopy] that
/// choice is inactive.
Future<FolderTransfer?> askCopyOrMove(BuildContext context, {bool canMove = true, bool canCopy = true}) {
  final texts = AppLocalizations.of(context);
  return showMenuSheet<FolderTransfer>(
    context,
    children: [
      MenuChoice(
        icon: Icons.drive_file_move_outlined,
        text: texts.moveTo,
        value: FolderTransfer.move,
        isEnabled: canMove,
      ),
      MenuChoice(icon: Icons.copy_outlined, text: texts.copyTo, value: FolderTransfer.copy, isEnabled: canCopy),
      MenuChoice<FolderTransfer>(icon: Icons.close, text: texts.cancel, value: null),
    ],
  );
}
