import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Most things recognized in one photo (`AUT-4`).
const int mostLabels = 5;

/// The words that can be recognized in photos, and how to tell from the numbers of the image model which ones fit.
///
/// The model turns a photo into a vector, and so it does with words. The closer the two are, the better a word fits.
/// How close is close enough differs from word to word. That was measured by `assets-source/make_labels.py`, which
/// makes the file.
class LabelVocabulary {
  LabelVocabulary._(this.version, this.names, this._general, this._vectors, this._means, this._spreads, this._limits);

  /// Reads the vocabulary from the content of its file. Throws a [FormatException] if that is damaged.
  ///
  /// The file has the length of a JSON text in 4 bytes, that text, and then one row of signed bytes for each word.
  factory LabelVocabulary.decode(Uint8List bytes) {
    if (bytes.length < 4) throw const FormatException('The vocabulary is too short');
    final start = 4 + ByteData.sublistView(bytes).getUint32(0, Endian.little);
    if (start > bytes.length) throw const FormatException('The vocabulary ends too early');
    final Object? head = jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 4, start)));
    if (head case {'version': final String version, 'length': final int length, 'labels': final List<Object?> labels}
        when length > 0) {
      final (names, general) = (<String>[], <String, List<String>>{});
      final (means, spreads, limits) = (<double>[], <double>[], <double>[]);
      for (final label in labels) {
        if (label case [final String name, final String words, final num mean, final num spread, final num limit]
            when spread > 0) {
          names.add(name);
          general[name] = words.split(' ').where((word) => word.isNotEmpty).toList();
          means.add(mean.toDouble());
          spreads.add(spread.toDouble());
          limits.add(limit.toDouble());
        } else {
          throw const FormatException('A word of the vocabulary is damaged');
        }
      }
      if (bytes.length != start + names.length * length) throw const FormatException('The vocabulary is incomplete');
      final raw = Int8List.sublistView(bytes, start);
      final vectors = [
        for (var i = 0; i < names.length; i++) _unit([for (var j = 0; j < length; j++) raw[i * length + j].toDouble()]),
      ];
      return LabelVocabulary._(version, List.unmodifiable(names), general, vectors, means, spreads, limits);
    }
    throw const FormatException('The vocabulary is damaged');
  }

  static Float32List _unit(List<double> values) {
    final length = sqrt(values.fold<double>(0, (sum, value) => sum + value * value));
    if (length == 0) throw const FormatException('A word of the vocabulary has no vector');
    return Float32List.fromList([for (final value in values) value / length]);
  }

  /// Changes with the words, the model or the limits. All photos are then recognized again.
  final String version;

  /// The words that can be recognized. They are keys, not texts for people.
  final List<String> names;

  final Map<String, List<String>> _general;
  final List<Float32List> _vectors;
  final List<double> _means;
  final List<double> _spreads;
  final List<double> _limits;

  /// How many numbers the model gives for a photo.
  int get length => _vectors.isEmpty ? 0 : _vectors.first.length;

  /// The words that fit the photo with the vector [photo] for sure, the best first, at most [mostLabels] (`AUT-4`).
  ///
  /// A general word is left out beside a more exact one, which says it too.
  List<String> recognize(Float32List photo) {
    if (photo.length != length) throw ArgumentError.value(photo.length, 'photo', 'must have $length numbers');
    final fits = [for (final vector in _vectors) _product(photo, vector)];
    // Some photos are close to every word.
    final usual = fits.fold<double>(0, (sum, fit) => sum + fit) / max(1, fits.length);
    final sure = <(double, String)>[];
    for (final (i, fit) in fits.indexed) {
      final over = (fit - usual - _means[i]) / _spreads[i] - _limits[i];
      if (over >= 0) sure.add((over, names[i]));
    }
    sure.sort((a, b) => b.$1.compareTo(a.$1));
    final said = {for (final (_, name) in sure) ...?_general[name]};
    return [
      for (final (_, name) in sure)
        if (!said.contains(name)) name,
    ].take(mostLabels).toList();
  }

  static double _product(Float32List a, Float32List b) {
    var sum = 0.0;
    for (var i = 0; i < a.length; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  /// [labels] and after them their general words, each once (`AUT-3`).
  List<String> withGeneral(Iterable<String> labels) =>
      {...labels, for (final label in labels) ...?_general[label]}.toList();

  /// Every word that a photo can have, also the general ones.
  Set<String> get allNames => {...names, for (final words in _general.values) ...words};
}

/// The texts of labels for people and for the search (`AUT-5`).
class LabelTexts {
  /// Creates the texts. [own] and [english] hold for each word its own text and those of its general words.
  const LabelTexts({required this.own, required this.english});

  /// No texts.
  static const none = LabelTexts(own: {}, english: {});

  /// In the language of the app.
  final Map<String, List<String>> own;

  /// In English.
  final Map<String, List<String>> english;

  /// The texts for [labels] as the library stores them, each once.
  List<String> of(String? labels) => {for (final label in labelsOf(labels)) ...?own[label]}.toList();
}

/// The words in a value of the library, where a space stands between them.
List<String> labelsOf(String? stored) => stored == null || stored.isEmpty ? const [] : stored.split(' ');
