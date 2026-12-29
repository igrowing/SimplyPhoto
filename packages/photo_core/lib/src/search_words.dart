import 'package:photo_core/src/places/fold_text.dart';
import 'package:photo_core/src/tags.dart';

final _between = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
final _digit = RegExp(r'\p{N}', unicode: true);
final _year = RegExp(r'^(19|20)\d\d$');
final _eastAsian = RegExp(r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]', unicode: true);

/// Words cameras put into names (`SEA-8`).
const _cameraWords = {'img', 'dcim', 'dsc', 'dscn', 'dscf', 'pxl', 'vid', 'mvimg', 'pano', 'burst', 'cover', 'image'};

/// A word the search offers.
class SearchWord {
  /// Creates the word.
  const SearchWord(this.text, {required this.count, required this.isTag});

  /// As it is written in the first photo.
  final String text;

  /// Number of photos with it.
  final int count;

  /// Whether it is a tag of the user.
  final bool isTag;
}

/// The words of a folder path below the root of the storage (`SEA-8`).
Iterable<String> wordsOfFolder(String path) => _wordsOf(path, allowsYears: true);

/// The words of a file name (`SEA-8`).
Iterable<String> wordsOfFileName(String name) {
  final end = name.lastIndexOf('.');
  return _wordsOf(end > 0 ? name.substring(0, end) : name, allowsYears: false);
}

Iterable<String> _wordsOf(String text, {required bool allowsYears}) => text.split(_between).where((word) {
  if (_digit.hasMatch(word)) return allowsYears && _year.hasMatch(word);
  if (_cameraWords.contains(word.toLowerCase())) return false;
  return word.length >= 3 || word.length == 2 && _eastAsian.hasMatch(word);
});

class _Word {
  _Word(this.text);

  final String text;
  int count = 0;
  bool isTag = false;
}

/// Collects the words that occur in the library (8.1).
class WordCollector {
  final _words = <String, _Word>{};
  final _folders = <String, List<String>>{};
  final _foldedPlaces = <String, String>{};

  /// Adds a photo in [folder]. Each word counts once per photo, whatever its case (`SEA-9`).
  ///
  /// [labels] are the texts of what was recognized in it, [persons] the names of those in it (`PEO-12`). [places] are
  /// the names of the place where it was taken. Spellings that differ only in accents count as one.
  void add({
    required String folder,
    required String name,
    Iterable<String> tags = const [],
    Iterable<String> places = const [],
    Iterable<String> labels = const [],
    Iterable<String> persons = const [],
  }) {
    final seen = <String>{};
    void count(String word, {required bool isTag, String? as}) {
      final key = as ?? word.toLowerCase();
      final entry = _words.putIfAbsent(key, () => _Word(word));
      if (isTag) entry.isTag = true;
      if (seen.add(key)) entry.count++;
    }

    for (final tag in tags) {
      // The album Favourites is the way to them.
      if (!isSameTag(tag, favoriteTag)) count(tag, isTag: true);
    }
    for (final text in labels.followedBy(persons)) {
      count(text, isTag: false);
    }
    for (final word in _folders.putIfAbsent(folder, () => wordsOfFolder(folder).toList())) {
      count(word, isTag: false);
    }
    for (final place in places) {
      count(place, isTag: false, as: _foldedPlaces.putIfAbsent(place, () => foldText(place)));
    }
    for (final word in wordsOfFileName(name)) {
      count(word, isTag: false);
    }
  }

  /// All words: tags first, then by number of photos, then by the alphabet (`SEA-5`).
  List<SearchWord> get words {
    final entries = _words.entries.toList()
      ..sort((a, b) {
        if (a.value.isTag != b.value.isTag) return a.value.isTag ? -1 : 1;
        final byCount = b.value.count.compareTo(a.value.count);
        return byCount != 0 ? byCount : a.key.compareTo(b.key);
      });
    return [
      for (final entry in entries) SearchWord(entry.value.text, count: entry.value.count, isTag: entry.value.isTag),
    ];
  }
}

int _startOfLastWord(String text) => text.lastIndexOf(RegExp(r'\s')) + 1;

/// The [words] that fit the word being typed at the end of [text]: those that start with it, then those that contain
/// it (`SEA-6`). All of them if no word is begun.
List<SearchWord> suggestedWords(List<SearchWord> words, String text) {
  final begun = text.substring(_startOfLastWord(text)).toLowerCase();
  if (begun.isEmpty) return words;
  final (starting, containing) = (<SearchWord>[], <SearchWord>[]);
  for (final word in words) {
    final place = word.text.toLowerCase().indexOf(begun);
    if (place >= 0) (place == 0 ? starting : containing).add(word);
  }
  return [...starting, ...containing];
}

/// [text] with [word] in place of the unfinished one, ready for another (`SEA-7`).
String withWord(String text, String word) => '${text.substring(0, _startOfLastWord(text))}$word ';
