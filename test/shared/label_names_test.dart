import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/label_names.dart';

void main() {
  final vocabulary = LabelVocabulary.decode(File('assets/labels.bin').readAsBytesSync());
  final english = lookupAppLocalizations(const Locale('en'));

  test('AUT-3 the vocabulary has 328 entries, and AUT-6 the length of the vectors of the model', () {
    expect((vocabulary.names.length, vocabulary.names.toSet().length, vocabulary.length), (328, 328, 512));
    expect(vocabulary.withGeneral(['dog']), ['dog', 'animal', 'pet']);
    expect(vocabulary.withGeneral(['woman', 'boy']), ['woman', 'boy', 'people', 'child']);
  });

  test('AUT-5 every word has a text', () {
    for (final name in vocabulary.allNames) {
      final text = english.labelName(name);
      expect(text, isNot(name));
      expect(text, matches(RegExp(r'^[A-Z][a-z ]+$')));
    }
    expect(english.labelName('iceCream'), 'Ice cream');
    // A word of a later version of the vocabulary.
    expect(english.labelName('unknown'), 'unknown');
  });

  test('AUT-3 the texts hold the general words', () {
    final texts = labelTexts(vocabulary, own: english, english: english);
    expect(texts.of('duck dog'), ['Duck', 'Animal', 'Bird', 'Dog', 'Pet']);
  });
}
