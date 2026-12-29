import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_name.dart';
import 'package:simplyphoto/shared/face_image.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/selected_mark.dart';

/// Space between tiles. The setting for photos does not apply (COL-2).
const double _tileGap = 8;

/// Width of a tile from which the number of tiles in a row follows: 2 on a phone in portrait.
const double _tileWidth = 200;

/// A part of the albums of a screen [width] wide: its title above its tiles (COL-1).
///
/// Without a [title] there are only tiles. If [total] is given, the part has more albums than these: the title tells
/// how many, and a tap on it calls [onOpen], unless that is `null` for now (COL-25).
List<Widget> albumPart(
  BuildContext context, {
  required String? title,
  required List<Album> albums,
  required double width,
  required Widget Function(BuildContext context, Album album, double side) tile,
  int? total,
  VoidCallback? onOpen,
}) {
  return [
    if (title != null)
      SliverToBoxAdapter(
        child: _PartTitle(title: title, total: total, onOpen: onOpen),
      ),
    _tiles(albums, width, tile),
  ];
}

class _PartTitle extends StatelessWidget {
  const _PartTitle({required this.title, required this.total, required this.onOpen});

  final String title;
  final int? total;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.titleMedium;
    const padding = EdgeInsets.fromLTRB(16, 16, 16, 8);
    final total = this.total;
    if (total == null) {
      return Padding(
        padding: padding,
        child: Semantics(header: true, child: Text(title, style: style)),
      );
    }
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(total);
    return MergeSemantics(
      child: Semantics(
        header: true,
        button: true,
        enabled: onOpen != null,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: padding,
            child: Row(
              children: [
                Expanded(child: Text(AppLocalizations.of(context).albumHeading(title, number), style: style)),
                Icon(Icons.chevron_right, color: onOpen == null ? theme.disabledColor : null),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The number of columns of tiles in [width] (COL-2).
int albumColumnsIn(double width) => columnsFor(width: width, cellWidth: _tileWidth);

/// How far from the top the row of the tile [index] begins, if there is no title above.
double albumTileOffset(int index, double width) {
  final columns = albumColumnsIn(width);
  return index ~/ columns * ((width - (columns - 1) * _tileGap) / columns + _tileGap);
}

Widget _tiles(List<Album> albums, double width, Widget Function(BuildContext context, Album album, double side) tile) {
  final columns = albumColumnsIn(width);
  final side = (width - (columns - 1) * _tileGap) / columns;
  return SliverGrid.builder(
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisSpacing: _tileGap,
      crossAxisSpacing: _tileGap,
    ),
    itemCount: albums.length,
    itemBuilder: (context, index) =>
        Builder(key: ValueKey(albums[index].id.key), builder: (context) => tile(context, albums[index], side)),
  );
}

/// Albums that a search found, without parts (SEA-20).
class FoundAlbums extends StatelessWidget {
  /// Shows the tiles of [albums].
  const FoundAlbums({required this.albums, required this.photos, required this.onTap, super.key});

  /// The albums.
  final List<Album> albums;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Called with the album the user tapped.
  final ValueChanged<Album> onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => CustomScrollView(
      slivers: [
        _tiles(
          albums,
          box.maxWidth,
          (context, album, side) => AlbumTile(album: album, photos: photos, side: side, onTap: () => onTap(album)),
        ),
      ],
    ),
  );
}

/// The square picture of an album with its name and number (COL-3, COL-4).
class AlbumTile extends StatelessWidget {
  /// Creates the tile of [album] with a side of [side].
  const AlbumTile({
    required this.album,
    required this.photos,
    required this.side,
    required this.onTap,
    this.onLongPress,
    this.isSelected = false,
    this.emptyIcon = Icons.photo_album_outlined,
    super.key,
  });

  /// What is shown.
  final Album album;

  /// Where previews come from.
  final PhotoRepository photos;

  /// Width and height.
  final double side;

  /// Opens the album, or selects it.
  final VoidCallback onTap;

  /// Starts selecting.
  final VoidCallback? onLongPress;

  /// Whether it is selected. Then it has the same mark as a selected photo.
  final bool isSelected;

  /// Shown while the album has no photos.
  final IconData emptyIcon;

  static const _shade = Color(0xA6000000);
  static const _labelPadding = EdgeInsets.fromLTRB(12, 0, 12, 8);

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final name = albumName(album, texts);
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(album.count);
    return Semantics(
      button: true,
      selected: isSelected,
      label: texts.albumTile(name, album.count),
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (album.face case final face?)
            FaceView(photos: photos, face: face, side: side)
          else
            _Collage(cover: album.cover, photos: photos, side: side, emptyIcon: emptyIcon),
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
                  padding: _labelPadding,
                  child: _Label(
                    // A person without a name has only a number (PEO-6).
                    name: album.face != null && album.name.isEmpty ? null : name,
                    number: number,
                    room: _labelPadding.deflateSize(Size.square(side)),
                  ),
                ),
              ),
            ],
          ),
          if (isSelected) const SelectedMark(),
          Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: onTap, onLongPress: onLongPress),
          ),
        ],
      ),
    );
  }
}

/// The whole name of an album and below it its number (COL-4).
class _Label extends StatelessWidget {
  const _Label({required this.name, required this.number, required this.room});

  final String? name;
  final String number;

  /// The most it can take up.
  final Size room;

  /// Sizes of the name's letters, compared to the usual one. A name that is too long for the tile gets smaller ones.
  static const _sizes = [1.0, 0.85, 0.7, 0.6];

  Size _measure(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.localeOf(context),
    )..layout(maxWidth: room.width);
    final size = painter.size;
    painter.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    // As the texts below get it, also with the phone's setting for bold text.
    final weight = MediaQuery.boldTextOf(context) ? FontWeight.bold : null;
    TextStyle styleOf(TextStyle? style) =>
        DefaultTextStyle.of(context).style.merge(style).copyWith(color: Colors.white, fontWeight: weight);
    final (large, numberStyle) = (styleOf(theme.titleLarge), styleOf(theme.titleMedium));
    final name = this.name;
    if (name == null) return Text(number, style: numberStyle, maxLines: 1, overflow: TextOverflow.ellipsis);
    // Lines end after a sign such as "_" or "/" if there is one, otherwise where the tile ends.
    final text = breakable(name);
    final height = room.height - _measure(context, '0', numberStyle).height;
    final styles = [for (final size in _sizes) large.apply(fontSizeFactor: size)];
    final style = styles.firstWhere(
      (style) => _measure(context, text, style).height <= height,
      orElse: () => styles.last,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: style,
          // Only the longest names in the largest text do not fit at all.
          maxLines: math.max(1, height ~/ _measure(context, '0', style).height),
          overflow: TextOverflow.ellipsis,
        ),
        Text(number, style: numberStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
  }
}

/// Up to [coverSize] photos that fill the tile.
class _Collage extends StatelessWidget {
  const _Collage({required this.cover, required this.photos, required this.side, required this.emptyIcon});

  final List<PhotoEntry> cover;
  final PhotoRepository photos;
  final double side;
  final IconData emptyIcon;

  /// The sky at sunset, for a tile without photos. The same in the light and the dark theme, like a photo.
  static const _sunset = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF2B3A67), Color(0xFF7B4B94), Color(0xFFE2677A), Color(0xFFFFB35C)],
  );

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
    if (cover.isEmpty) {
      return DecoratedBox(
        decoration: const BoxDecoration(gradient: _sunset),
        child: Align(
          alignment: const Alignment(0, -0.4),
          child: Icon(emptyIcon, size: side / 4, color: Colors.white),
        ),
      );
    }
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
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
