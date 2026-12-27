import 'dart:convert';
import 'dart:typed_data';

import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

/// A vocabulary whose words stand at right angles to each other. The model says how much of each it sees.
Uint8List fileOf(Map<String, String> words, {Object? spread = 0.1}) {
  final names = words.keys.toList();
  final head = utf8.encode(
    jsonEncode({
      'version': '1',
      'length': names.length,
      'labels': [
        for (final name in names) [name, words[name], 0, spread, 2],
      ],
    }),
  );
  return Uint8List.fromList([
    ...(ByteData(4)..setUint32(0, head.length, Endian.little)).buffer.asUint8List(),
    ...head,
    for (var i = 0; i < names.length; i++)
      for (var j = 0; j < names.length; j++) i == j ? 127 : 0,
  ]);
}

void main() {
  const words = {'dog': 'animal pet', 'bird': 'animal', 'duck': 'animal bird', 'car': 'vehicle', 'fog': '', 'a': ''};
  final vocabulary = LabelVocabulary.decode(fileOf({...words, 'b': '', 'c': '', 'd': '', 'e': '', 'f': ''}));
  Float32List seen(Map<String, double> fits) =>
      Float32List.fromList([for (final name in vocabulary.names) fits[name] ?? 0]);

  test('AUT-4 only what is sure is recognized, the best first', () {
    expect(vocabulary.recognize(seen({'car': 0.5, 'dog': 0.9, 'fog': 0.2})), ['dog', 'car']);
    expect(vocabulary.recognize(seen({})), isEmpty);
    // Everything fits alike, so nothing is special.
    expect(vocabulary.recognize(seen({for (final name in vocabulary.names) name: 0.9})), isEmpty);
  });

  test('AUT-4 at most 5 things are recognized', () {
    final all = {
      for (final (i, name) in const ['a', 'b', 'c', 'd', 'e', 'f'].indexed) name: 0.99 - i / 100,
    };
    expect(vocabulary.recognize(seen(all)), ['a', 'b', 'c', 'd', 'e']);
  });

  test('AUT-3 a word brings its general words, and replaces them', () {
    expect(vocabulary.withGeneral(['dog', 'duck', 'fog']), ['dog', 'duck', 'fog', 'animal', 'pet', 'bird']);
    expect(vocabulary.recognize(seen({'bird': 0.9, 'duck': 0.8})), ['duck']);
    expect(vocabulary.allNames, containsAll(['dog', 'animal', 'vehicle']));
  });

  test('AUT-6 a damaged vocabulary is refused', () {
    final file = fileOf(words);
    for (final damaged in [
      Uint8List(0),
      Uint8List.sublistView(file, 0, 20),
      Uint8List.sublistView(file, 0, file.length - 1),
      Uint8List.fromList([...file.take(4), 0x5b, ...file.skip(5)]),
      fileOf(words, spread: 0),
      fileOf(words, spread: 'x'),
    ]) {
      expect(() => LabelVocabulary.decode(damaged), throwsFormatException);
    }
    expect(() => vocabulary.recognize(Float32List(3)), throwsArgumentError);
  });

  test('AUT-5 texts of labels, each once', () {
    const texts = LabelTexts(
      own: {
        'dog': ['Hund', 'Tier'],
        'bird': ['Vogel', 'Tier'],
      },
      english: {},
    );
    expect(texts.of('dog bird old'), ['Hund', 'Tier', 'Vogel']);
    expect([...texts.of(null), ...texts.of('')], isEmpty);
  });

  group('waiting', () {
    TaggingState? wait({
      int battery = 80,
      bool isCharging = false,
      bool isWarm = false,
      int waiting = 1000,
      bool onlyCharging = false,
      bool isCancelled = false,
    }) => reasonToWait(
      DeviceState(battery: battery, isCharging: isCharging, isWarm: isWarm, isBackgroundRestricted: false),
      waiting: waiting,
      onlyCharging: onlyCharging,
      isCancelled: isCancelled,
    );

    test('AUT-9 up to 50 photos at any battery level, AUT-11 more wait for the charger below 20 %', () {
      expect(wait(), isNull);
      expect(wait(battery: 20), isNull);
      expect(wait(battery: 19), TaggingState.charger);
      expect(wait(battery: 19, isCharging: true), isNull);
      expect(wait(battery: 1, waiting: 50), isNull);
      expect(wait(battery: 1, waiting: 51), TaggingState.charger);
    });

    test('AUT-11 with "only when charging" it always waits for the charger, AUT-10 after cancelling too', () {
      expect(wait(onlyCharging: true, waiting: 1), TaggingState.charger);
      expect(wait(onlyCharging: true, isCharging: true), isNull);
      expect(wait(isCancelled: true, waiting: 1), TaggingState.charger);
      expect(wait(isCancelled: true, isCharging: true), isNull);
    });

    test('AUT-12 a warm device waits, also with a charger', () {
      expect(wait(isWarm: true, isCharging: true, waiting: 1), TaggingState.cooling);
    });
  });
}
