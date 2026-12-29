import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/copy_or_move.dart';
import 'package:simplyphoto/shared/photo_commands.dart';

/// [PhotoCommands] that do nothing while the app is pinned, whoever calls them (PIN-3, PIN-5).
class PinnedCommands implements PhotoCommands {
  /// Passes everything on to [_commands] unless [_isPinned].
  const PinnedCommands(this._commands, this._isPinned);

  final PhotoCommands _commands;
  final ValueListenable<bool> _isPinned;

  Future<bool> _unlessPinned(Future<bool> Function() command) async => !_isPinned.value && await command();

  @override
  bool get isTelling => _commands.isTelling;

  @override
  Future<bool> share(BuildContext context, List<PhotoId> ids) => _unlessPinned(() => _commands.share(context, ids));

  @override
  Future<bool> toggleFavourite(BuildContext context, List<PhotoId> ids) =>
      _unlessPinned(() => _commands.toggleFavourite(context, ids));

  @override
  Future<bool> setTags(BuildContext context, List<PhotoId> ids) => _unlessPinned(() => _commands.setTags(context, ids));

  @override
  Future<bool> editProperties(BuildContext context, List<PhotoId> ids) =>
      _unlessPinned(() => _commands.editProperties(context, ids));

  @override
  Future<void> showInMap(BuildContext context, List<PhotoId> ids) async {
    if (!_isPinned.value) await _commands.showInMap(context, ids);
  }

  @override
  Future<bool> copy(BuildContext context, List<PhotoId> ids) => _unlessPinned(() => _commands.copy(context, ids));

  @override
  Future<bool> move(BuildContext context, List<PhotoId> ids) => _unlessPinned(() => _commands.move(context, ids));

  @override
  Future<bool> transferAlbums(BuildContext context, List<Album> albums, FolderTransfer kind) =>
      _unlessPinned(() => _commands.transferAlbums(context, albums, kind));

  @override
  Future<bool> removeFromPerson(BuildContext context, int person, List<PhotoId> ids) =>
      _unlessPinned(() => _commands.removeFromPerson(context, person, ids));

  @override
  Future<bool> useAsMainFace(BuildContext context, int person, PhotoId id) =>
      _unlessPinned(() => _commands.useAsMainFace(context, person, id));

  @override
  Future<bool> rename(BuildContext context, PhotoId id) => _unlessPinned(() => _commands.rename(context, id));

  @override
  Future<bool> delete(BuildContext context, List<PhotoId> ids, {AlbumRemoval? album}) =>
      _unlessPinned(() => _commands.delete(context, ids, album: album));

  @override
  Future<bool> restore(BuildContext context, List<PhotoId> ids) => _unlessPinned(() => _commands.restore(context, ids));

  @override
  Future<bool> erase(BuildContext context, List<PhotoId> ids) => _unlessPinned(() => _commands.erase(context, ids));
}
