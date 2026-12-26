import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// Which folders the Camera tab shows: what was found, and all others to add (CAM-4).
class CameraFoldersScreen extends StatefulWidget {
  /// Creates the screen.
  const CameraFoldersScreen({required this.settings, required this.photos, super.key});

  /// Holds the choice.
  final AppSettings settings;

  /// Knows the folders.
  final PhotoRepository photos;

  @override
  State<CameraFoldersScreen> createState() => _CameraFoldersScreenState();
}

class _CameraFoldersScreenState extends State<CameraFoldersScreen> {
  static final _log = Logger('CameraFoldersScreen');

  late final Future<List<PhotoFolder>> _folders = _read();

  /// The chosen folders come first. They keep their place while the user changes the choice.
  Future<List<PhotoFolder>> _read() async {
    try {
      final options = widget.settings.library;
      final folders = await widget.photos.folders();
      return [...folders.where(options.isInCameraTab), ...folders.where((folder) => !options.isInCameraTab(folder))];
    } on Exception catch (e, s) {
      _log.severe('The folders could not be read', e, s);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(texts.cameraFolders)),
      body: FutureBuilder(
        future: _folders,
        builder: (context, snapshot) {
          if (snapshot.hasError) return MessageView(icon: Icons.error_outline, text: texts.photosFailed);
          final folders = snapshot.data;
          if (folders == null) return const SizedBox.shrink();
          if (folders.isEmpty) return MessageView(icon: Icons.folder_off_outlined, text: texts.noFolders);
          return ListenableBuilder(
            listenable: widget.settings,
            builder: (context, _) {
              final options = widget.settings.library;
              return ListView.builder(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                itemCount: folders.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(padding: const EdgeInsets.all(16), child: Text(texts.cameraFoldersText));
                  }
                  final folder = folders[index - 1];
                  final count = texts.photoCount(folder.count);
                  return CheckboxListTile(
                    title: Text(
                      folder.isInternal ? folder.path : '${texts.memoryCard}: ${folder.path}',
                      textDirection: folder.isInternal ? TextDirection.ltr : null,
                      textAlign: TextAlign.start,
                    ),
                    subtitle: Text(isCameraFolder(folder.path) ? '$count\n${texts.cameraFoldersFound}' : count),
                    value: options.isInCameraTab(folder),
                    // From the value now: a second tap may come before this list is built again.
                    onChanged: (isIncluded) => unawaited(
                      widget.settings.setLibrary(
                        widget.settings.library.withCameraFolder(folder, isIncluded: isIncluded ?? false),
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
