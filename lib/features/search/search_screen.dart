import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/search/photo_search_controller.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/history_field.dart';
import 'package:simplyphoto/shared/input_histories.dart';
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

/// Finds photos by words (8). Returns the text to show as a gallery, an empty one to end the search (SEA-17), and
/// `null` if the user went back.
class SearchScreen extends StatefulWidget {
  /// Creates the screen.
  const SearchScreen({
    required this.photos,
    required this.words,
    required this.histories,
    required this.order,
    this.onOpen,
    this.initial = '',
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

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_controller.isNothingFound) return;
    final query = _controller.query;
    unawaited(widget.histories.add(searchHistory, query));
    Navigator.pop(context, query);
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
      hintText: texts.searchHint,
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
        final count = _controller.query.isNotEmpty && _controller.query == _controller.foundFor
            ? _controller.found?.length
            : null;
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
                  Expanded(
                    child: LayoutBuilder(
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
                          onPressed: _controller.isNothingFound ? null : () => unawaited(_finish()),
                          child: Text(
                            count == null
                                ? texts.searchAllWords
                                : texts.albumHeading(
                                    texts.searchAllWords,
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
