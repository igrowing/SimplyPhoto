import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// The albums the user hid, with the way back (COL-13, COL-23).
class HiddenAlbumsScreen extends StatefulWidget {
  /// Creates the screen.
  const HiddenAlbumsScreen({required this.settings, required this.photos, super.key});

  /// Holds the choices.
  final AppSettings settings;

  /// Knows the folders.
  final PhotoRepository photos;

  @override
  State<HiddenAlbumsScreen> createState() => _HiddenAlbumsScreenState();
}

class _HiddenAlbumsScreenState extends State<HiddenAlbumsScreen> {
  static final _log = Logger('HiddenAlbumsScreen');

  late final Future<List<PhotoFolder>> _folders = _read();
  final _busy = <String>{};

  Future<List<PhotoFolder>> _read() async {
    try {
      return await widget.photos.hiddenFolders();
    } on Exception catch (e, s) {
      _log.severe('The hidden folders could not be read', e, s);
      rethrow;
    }
  }

  Future<void> _showAgain(AlbumId id, PhotoFolder? hiddenFromAll) async {
    if (!_busy.add(id.key)) return;
    setState(() {});
    final settings = widget.settings;
    try {
      if (hiddenFromAll != null) {
        await widget.photos.setHiddenFromAllApps(hiddenFromAll, isHidden: false);
        await settings.setAlbums(settings.albums.withHiddenFromAll(hiddenFromAll, isHidden: false));
      }
      await settings.setLibrary(settings.library.withHidden(id, isHidden: false));
    } on FolderException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).folderFailed)));
      }
    } finally {
      _busy.remove(id.key);
      if (mounted) setState(() {});
    }
  }

  List<Widget> _buildAlbums(List<PhotoFolder> found, AppLocalizations texts) {
    final LibraryOptions(:hiddenFolders, :hiddenMessengers) = widget.settings.library;
    final fromAll = {for (final folder in widget.settings.albums.hiddenFromAll) folder.key: folder};
    final folders = {for (final folder in hiddenFolders) folder.key: folder, ...fromAll};
    final counts = {for (final folder in found) folder.key: folder.count};
    return [
      for (final messenger in Messenger.values)
        if (hiddenMessengers.contains(messenger))
          _tile(
            MessengerAlbumId(messenger),
            name: messenger.title,
            count: [
              for (final folder in found)
                if (messengerOf(folder.path) == messenger) folder.count,
            ].fold(0, (sum, count) => sum + count),
          ),
      for (final MapEntry(:key, value: folder) in folders.entries)
        _tile(
          FolderAlbumId(folder),
          name: folder.path.isEmpty ? texts.internalStorage : folder.path.split('/').last,
          path: folder.isInternal ? folder.path : '${texts.memoryCard}: ${folder.path}',
          count: counts[key] ?? fromAll[key]?.count ?? 0,
          hiddenFromAll: fromAll[key],
        ),
    ];
  }

  Widget _tile(AlbumId id, {required String name, required int count, String path = '', PhotoFolder? hiddenFromAll}) {
    final texts = AppLocalizations.of(context);
    return ListTile(
      key: ValueKey(id.key),
      title: Text(name),
      subtitle: Text(
        [
          if (path.isNotEmpty) path,
          texts.photoCount(count),
          if (hiddenFromAll != null) texts.hiddenFromAllMark,
        ].join('\n'),
      ),
      trailing: TextButton(
        onPressed: _busy.contains(id.key) ? null : () => unawaited(_showAgain(id, hiddenFromAll)),
        child: Text(texts.showAgain),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(texts.hiddenAlbums)),
      body: FutureBuilder(
        future: _folders,
        builder: (context, snapshot) {
          if (snapshot.hasError) return MessageView(icon: Icons.error_outline, text: texts.photosFailed);
          final found = snapshot.data;
          if (found == null) return const SizedBox.shrink();
          return ListenableBuilder(
            listenable: widget.settings,
            builder: (context, _) {
              final albums = _buildAlbums(found, texts);
              if (albums.isEmpty) return MessageView(icon: Icons.visibility_outlined, text: texts.noHiddenAlbums);
              return ListView(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                children: [
                  Padding(padding: const EdgeInsets.all(16), child: Text(texts.hiddenAlbumsText)),
                  ...albums,
                ],
              );
            },
          );
        },
      ),
    );
  }
}
