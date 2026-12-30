import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/search/photo_search_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/history_field.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/motion_badge.dart';
import 'package:simplyphoto/shared/photo_hero.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/video_badge.dart';
import 'package:simplyphoto/shared/word_list.dart';

/// Name of the search field in the histories.
const searchHistory = 'search';

/// Width of a photo in the preview from which the number in a row follows.
const double _previewWidth = 110;

/// Height below the text field from which the button has its place.
const double _roomForButton = 200;

/// Opens the photo at an index of a list. The scope is that of its [PhotoHero].
typedef FoundPhotoOpener = void Function(
  PhotoList list,
  int index, {
  required PhotoSource source,
  required SortOrder order,
  required Object scope,
});

/// What the user searched for.
sealed class SearchAnswer {
  const SearchAnswer();
}

/// Photos that fit [text]. An empty text ends the search (SEA-17).
final class PhotosSearched extends SearchAnswer {
  /// Creates it.
  const PhotosSearched(this.text);

  /// The words.
  final String text;
}

/// Albums with [text] in their name (SEA-20). An empty text ends the search.
final class AlbumsSearched extends SearchAnswer {
  /// Creates it.
  const AlbumsSearched(this.text);

  /// Parts of the name.
  final String text;
}

/// One album that was tapped in the preview.
final class AlbumFound extends SearchAnswer {
  /// Creates it.
  const AlbumFound(this.album);

  /// The album.
  final Album album;
}

/// Finds albums by their names, for the Albums tab (SEA-20).
class AlbumSearch {
  /// Creates it.
  const AlbumSearch({required this.find, required this.build, this.isActive = false});

  /// The albums with the text in their name.
  final List<Album> Function(String text) find;

  /// Shows albums as tiles.
  final Widget Function(BuildContext context, List<Album> albums, ValueChanged<Album> onTap) build;

  /// Whether the active search is one for albums.
  final bool isActive;
}

/// Finds photos by words (8), and albums by their names where these are shown. Returns a [SearchAnswer], or `null` if
/// the user went back.
class SearchScreen extends StatefulWidget {
  /// Creates the screen.
  const SearchScreen({
    required this.photos,
    required this.words,
    required this.histories,
    required this.order,
    this.onOpen,
    this.initial = '',
    this.albums,
    super.key,
  });

  /// The library.
  final PhotoRepository photos;

  /// The words to choose from.
  final WordList words;

  /// Earlier searches (SEA-19).
  final InputHistories histories;

  /// Order of the photos.
  final SortOrder order;

  /// Text of the active search.
  final String initial;

  /// Finds albums if the user asks for that. `null` where there are none.
  final AlbumSearch? albums;

  /// Opens a photo of the preview (SEA-14). While a photo is chosen for something there is none, and the tap shows all
  /// photos found (GAL-8).
  final FoundPhotoOpener? onOpen;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final _controller = PhotoSearchController(
    photos: widget.photos,
    words: widget.words,
    order: widget.order,
    initial: widget.initial,
  );
  final _focus = FocusNode();
  late bool _onlyAlbums = widget.albums?.isActive ?? false;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The albums found, `null` if photos are searched for.
  List<Album>? get _albums => _onlyAlbums ? widget.albums?.find(_controller.query) : null;

  bool get _isNothingFound => _albums?.isEmpty ?? _controller.isNothingFound;

  Future<void> _finish() async {
    if (_isNothingFound) return;
    final query = _controller.query;
    unawaited(widget.histories.add(searchHistory, query));
    Navigator.pop<SearchAnswer>(context, _onlyAlbums ? AlbumsSearched(query) : PhotosSearched(query));
  }

  void _openAlbum(Album album) {
    unawaited(widget.histories.add(searchHistory, _controller.query));
    Navigator.pop<SearchAnswer>(context, AlbumFound(album));
  }

  Future<void> _chooseEarlier() async {
    final chosen = await showHistory(context, widget.histories, searchHistory);
    if (chosen != null && mounted) setFieldText(_controller.text, chosen);
  }

  void _openPhoto(int index) {
    final found = _controller.found;
    if (found == null || index >= found.length) return;
    final onOpen = widget.onOpen;
    if (onOpen == null) return unawaited(_finish());
    _focus.unfocus();
    unawaited(widget.histories.add(searchHistory, _controller.foundFor));
    onOpen(found, index, source: _controller.source, order: widget.order, scope: _controller);
  }

  Widget _buildField(AppLocalizations texts) => TextField(
    controller: _controller.text,
    focusNode: _focus,
    autofocus: true,
    autocorrect: false,
    textInputAction: TextInputAction.search,
    // The screen decides whether the keyboard goes.
    onEditingComplete: () {},
    onSubmitted: (_) => unawaited(_finish()),
    decoration: InputDecoration(
      border: InputBorder.none,
      hintText: _onlyAlbums ? texts.albumNameHint : texts.searchHint,
      suffixIcon: _controller.text.text.isEmpty
          ? null
          : IconButton(
              icon: const Icon(Icons.clear),
              tooltip: texts.clear,
              onPressed: () {
                _controller.text.clear();
                _focus.requestFocus();
              },
            ),
    ),
  );

  Widget _buildAlbums(AlbumSearch search, List<Album> albums, AppLocalizations texts) => albums.isEmpty
      ? Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(texts.nothingFound(_controller.query), textAlign: TextAlign.center),
          ),
        )
      : Listener(onPointerDown: (_) => _focus.unfocus(), child: search.build(context, albums, _openAlbum));

  Widget _buildWords(AppLocalizations texts) {
    final words = _controller.suggestions;
    if (words == null || words.isEmpty && _controller.query.isNotEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(words == null ? texts.collectingWords : texts.noWordFits, textAlign: TextAlign.center),
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final numbers = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag());
    return ListView.builder(
      // Begins at the best word again after each letter.
      key: ValueKey(_controller.text.text),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.zero,
      itemCount: words.length,
      itemExtent: 48,
      itemBuilder: (context, index) {
        final SearchWord(:text, :count, :isTag) = words[index];
        return InkWell(
          onTap: () {
            _focus.unfocus();
            _controller.choose(text);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                SizedBox(width: 28, child: isTag ? Icon(Icons.star_rounded, size: 18, color: colors.primary) : null),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    semanticsLabel: isTag ? texts.ownTag(text) : null,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
                Text(numbers.format(count), style: TextStyle(color: colors.onSurfaceVariant)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreview(AppLocalizations texts) {
    final found = _controller.found;
    if (found == null) return const SizedBox.shrink();
    if (found.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(texts.nothingFound(_controller.foundFor), textAlign: TextAlign.center),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final columns = columnsFor(width: box.maxWidth, cellWidth: _previewWidth);
        final side = (box.maxWidth - (columns - 1) * 2) / columns;
        return Listener(
          onPointerDown: (_) => _focus.unfocus(),
          child: GridView.builder(
            padding: EdgeInsets.zero,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
            ),
            itemCount: found.length,
            itemBuilder: (context, index) {
              final entry = found[index];
              final isVideo = entry.kind == PhotoKind.video;
              return Semantics(
                key: ValueKey(entry.id.value),
                button: true,
                label: isVideo
                    ? texts.videoNumber(index + 1, found.length)
                    : entry.isMotion
                    ? '${texts.photoNumber(index + 1, found.length)}, ${texts.motionPhoto}'
                    : texts.photoNumber(index + 1, found.length),
                child: GestureDetector(
                  onTap: () => _openPhoto(index),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PhotoHero(
                        scope: _controller,
                        photos: widget.photos,
                        id: entry.id,
                        modified: entry.modified,
                        child: PhotoPreview(photos: widget.photos, entry: entry, side: side),
                      ),
                      if (isVideo) PositionedDirectional(top: 4, end: 4, child: VideoBadge(duration: entry.duration)),
                      if (entry.isMotion) const PositionedDirectional(top: 4, end: 4, child: MotionBadge()),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, _controller.text]),
      builder: (context, _) {
        final (search, albums) = (widget.albums, _albums);
        final count =
            albums?.length ??
            (_controller.query.isNotEmpty && _controller.query == _controller.foundFor
                ? _controller.found?.length
                : null);
        final action = albums == null ? texts.searchAllWords : texts.searchAlbums;
        final (words, preview) = (_buildWords(texts), _buildPreview(texts));
        final hasPreview = _controller.found != null;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: _buildField(texts),
            actions: [
              IconButton(
                icon: const Icon(Icons.history),
                tooltip: texts.earlierEntries,
                onPressed: () => unawaited(_chooseEarlier()),
              ),
            ],
          ),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, whole) => Column(
                children: [
                  if (search != null)
                    CheckboxListTile(
                      value: _onlyAlbums,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(texts.onlyAlbumNames, style: Theme.of(context).textTheme.bodyLarge),
                      onChanged: (value) {
                        setState(() => _onlyAlbums = value ?? false);
                        // The user goes on typing.
                        _focus.requestFocus();
                      },
                    ),
                  Expanded(
                    child: search != null && albums != null
                        ? _buildAlbums(search, albums, texts)
                        : LayoutBuilder(
                            // Beside each other if there is more width than height (SEA-13).
                            builder: (context, box) => Flex(
                              direction: box.maxWidth > box.maxHeight * 1.2 ? Axis.horizontal : Axis.vertical,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 2, child: words),
                                if (hasPreview) Expanded(flex: 3, child: preview),
                              ],
                            ),
                          ),
                  ),
                  // Above a keyboard in landscape the words need the room, and the keyboard has a key for this.
                  if (whole.maxHeight >= _roomForButton)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _isNothingFound ? null : () => unawaited(_finish()),
                          child: Text(
                            count == null
                                ? action
                                : texts.albumHeading(
                                    action,
                                    NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag())
                                        .format(count),
                                  ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
