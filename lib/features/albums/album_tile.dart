import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/photo_preview.dart';

/// The name of [album] on the screen.
String albumName(Album album, AppLocalizations texts) => switch (album.id) {
  FixedAlbumId(album: FixedAlbum.favourites) => texts.favourites,
  FixedAlbumId(album: FixedAlbum.tagged) => texts.tagged,
  FixedAlbumId(album: FixedAlbum.allPhotos) => texts.allPhotos,
  FixedAlbumId(album: FixedAlbum.allVideos) => texts.allVideos,
  FixedAlbumId(album: FixedAlbum.everything) => texts.everything,
  FolderAlbumId(folder: PhotoFolder(path: '', isInternal: true)) => texts.internalStorage,
  MessengerAlbumId() || FolderAlbumId() => album.name,
};

/// The square picture of an album with its name and number (COL-3, COL-4).
class AlbumTile extends StatelessWidget {
  /// Creates the tile of [album] with a side of [side].
  const AlbumTile({
    required this.album,
    required this.photos,
    required this.side,
    required this.onTap,
    required this.onLongPress,
    super.key,
  });

  /// What is shown.
  final Album album;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Width and height.
  final double side;

  /// Opens the album.
  final VoidCallback onTap;

  /// Opens its menu.
  final VoidCallback onLongPress;

  static const _shade = Color(0xA6000000);

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final name = albumName(album, texts);
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(album.count);
    final style = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: texts.albumTile(name, album.count),
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _Collage(cover: album.cover, photos: photos, side: side),
          Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Above the letters the picture darkens gradually.
              const Flexible(
                child: SizedBox(
                  height: 40,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), _shade],
                      ),
                    ),
                  ),
                ),
              ),
              ColoredBox(
                color: _shade,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: style.titleLarge?.copyWith(color: Colors.white),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        number,
                        style: style.titleMedium?.copyWith(color: Colors.white),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: onTap, onLongPress: onLongPress),
          ),
        ],
      ),
    );
  }
}

/// Up to [coverSize] photos that fill the tile.
class _Collage extends StatelessWidget {
  const _Collage({required this.cover, required this.photos, required this.side});

  final List<PhotoEntry> cover;
  final PhotoRepository photos;
  final double side;

  static const _gap = SizedBox.square(dimension: 1);

  Widget _photo(int index, double side) => Expanded(
    child: PhotoPreview(key: ValueKey(cover[index].id.value), photos: photos, entry: cover[index], side: side),
  );

  Widget _pair(int first, Axis direction) => Expanded(
    child: Flex(
      direction: direction,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_photo(first, side / 2), _gap, _photo(first + 1, side / 2)],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (cover.isEmpty) {
      return ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Align(
          alignment: const Alignment(0, -0.4),
          child: Icon(Icons.photo_album_outlined, size: side / 4, color: colors.onSurfaceVariant),
        ),
      );
    }
    return ColoredBox(
      color: colors.surface,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: switch (cover.length) {
          1 => [_photo(0, side)],
          // Each half is as high as the tile.
          2 => [_photo(0, side), _gap, _photo(1, side)],
          3 => [_photo(0, side), _gap, _pair(1, Axis.vertical)],
          _ => [_pair(0, Axis.vertical), _gap, _pair(2, Axis.vertical)],
        },
      ),
    );
  }
}
