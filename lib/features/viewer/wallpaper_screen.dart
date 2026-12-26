import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/viewer/photo_page.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

/// Chooses the part of a photo that becomes the wallpaper, in the shape of the screen (VIE-26).
///
/// Closes with `true` after the wallpaper was set.
class WallpaperScreen extends StatefulWidget {
  /// Creates the screen for [entry], whose width / height is [aspect].
  const WallpaperScreen({
    required this.photos,
    required this.actions,
    required this.entry,
    required this.aspect,
    super.key,
  });

  /// Where the photo comes from.
  final PhotoRepository photos;

  /// Sets the wallpaper.
  final PhotoActions actions;

  /// The photo.
  final PhotoEntry entry;

  /// Width / height of the photo.
  final double aspect;

  @override
  State<WallpaperScreen> createState() => _WallpaperScreenState();
}

class _WallpaperScreenState extends State<WallpaperScreen> {
  static final _log = Logger('WallpaperScreen');

  final _view = TransformationController();
  Size _screen = Size.zero;
  bool _isBusy = false;

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  /// Size at which the photo just covers the screen.
  Size get _photo {
    final width = math.max(_screen.width, _screen.height * widget.aspect);
    return Size(width, width / widget.aspect);
  }

  void _centre(Size screen) {
    if (screen == _screen) return;
    _screen = screen;
    final photo = _photo;
    _view.value = Matrix4.translationValues(-(photo.width - screen.width) / 2, -(photo.height - screen.height) / 2, 0);
  }

  Future<void> _set({required bool home, required bool lock}) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    final (start, end) = (_view.toScene(Offset.zero), _view.toScene(_screen.bottomRight(Offset.zero)));
    final photo = _photo;
    final part = (
      left: (start.dx / photo.width).clamp(0.0, 1.0),
      top: (start.dy / photo.height).clamp(0.0, 1.0),
      right: (end.dx / photo.width).clamp(0.0, 1.0),
      bottom: (end.dy / photo.height).clamp(0.0, 1.0),
    );
    final width = (_screen.width * MediaQuery.devicePixelRatioOf(context)).round();
    try {
      await widget.actions.setWallpaper(
        await widget.photos.address(widget.entry.id),
        part,
        width: width,
        home: home,
        lock: lock,
      );
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (e, s) {
      _log.warning('The wallpaper could not be set', e, s);
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).wallpaperFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final surface = Theme.of(context).colorScheme.surface.withValues(alpha: 0.8);
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, box) {
          _centre(box.biggest);
          final photo = _photo;
          return Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                transformationController: _view,
                constrained: false,
                minScale: 1,
                maxScale: 5,
                child: SizedBox.fromSize(
                  size: photo,
                  child: Image(
                    image: ScreenPhotoImage(
                      photos: widget.photos,
                      id: widget.entry.id,
                      modified: widget.entry.modified,
                      pixels: (photo.longestSide * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 4096),
                    ),
                    fit: BoxFit.fill,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => Center(
                      child: Text(texts.photoUnreadable, style: const TextStyle(color: Colors.white)),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.topCenter,
                child: Material(
                  color: surface,
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        BackButton(onPressed: () => Navigator.pop(context)),
                        Expanded(child: Text(texts.wallpaperHint)),
                        const SizedBox(width: 16),
                      ],
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: _isBusy
                    ? const Padding(
                        padding: EdgeInsets.all(48),
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : PhotoToolbar(
                        buttons: [
                          ToolbarButton(
                            icon: Icons.home_outlined,
                            label: texts.homeScreen,
                            onPressed: () => unawaited(_set(home: true, lock: false)),
                          ),
                          ToolbarButton(
                            icon: Icons.lock_outline,
                            label: texts.lockScreen,
                            onPressed: () => unawaited(_set(home: false, lock: true)),
                          ),
                          ToolbarButton(
                            icon: Icons.smartphone,
                            label: texts.bothScreens,
                            onPressed: () => unawaited(_set(home: true, lock: true)),
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
