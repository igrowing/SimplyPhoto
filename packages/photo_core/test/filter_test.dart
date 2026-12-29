import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

void main() {
  final full = PhotoFilter(
    place: 'Pets',
    album: const FolderAlbumId(PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 0)),
    words: 'dog beach',
    withTags: const ['Rome'],
    withoutTags: const ['Work', 'favorite'],
    isUntagged: true,
    isWithoutLabels: true,
    taken: DayRange(from: DateTime.utc(2024, 5), to: DateTime.utc(2024, 5, 31)),
    modified: DayRange(to: DateTime.utc(2025)),
    area: const PhotoArea(south: -10.5, north: 20, west: 170, east: -170),
    minRating: 3,
    kind: PhotoKind.video,
  );

  test('26.3 an album file keeps all conditions and the order', () {
    const order = SortOrder(SortField.size, descending: true);
    final (filter, read) = decodeSavedAlbum(encodeSavedAlbum(full, order));
    expect(filter, full);
    expect(filter.toJson(), full.toJson());
    expect(read, order);
    for (final album in const [FixedAlbumId(FixedAlbum.tagged), MessengerAlbumId(Messenger.signal)]) {
      expect(PhotoFilter.fromJson(PhotoFilter(album: album).toJson()).album, album);
    }
  });

  test('26.3 only an album file with the condition of version 2 has that version', () {
    String encode(PhotoFilter filter) => encodeSavedAlbum(filter, SortOrder.initial);
    expect(encode(const PhotoFilter(isWithoutLabels: true)), contains('"version": 2'));
    expect(encode(const PhotoFilter(isUntagged: true)), contains('"version": 1'));
  });

  test('26.3 an album file with unknown content is refused', () {
    for (final text in [
      '',
      '[]',
      '{"version":3,"filter":{},"order":"date desc"}',
      '{"version":1,"filter":{},"order":"colour desc"}',
      '{"version":1,"filter":{},"order":"date desc","more":1}',
      '{"version":1,"filter":{"mood":"happy"},"order":"date desc"}',
      '{"version":1,"filter":{"minRating":6},"order":"date desc"}',
      '{"version":1,"filter":{"takenFrom":"2024-02-30"},"order":"date desc"}',
      '{"version":1,"filter":{"south":91},"order":"date desc"}',
      '{"version":1,"filter":{"album":{"folder":"x"}},"order":"date desc"}',
    ]) {
      expect(() => decodeSavedAlbum(text), throwsFormatException, reason: text);
    }
  });

  test('FIL-1 a filter with empty fields restricts nothing', () {
    expect(const PhotoFilter().isEmpty, isTrue);
    expect(const PhotoFilter(place: ' ', words: ' ').isEmpty, isTrue);
    expect(full.isEmpty, isFalse);
    expect(full.withoutKind().kind, isNull);
    expect(full.withoutKind().minRating, 3);
  });

  test('FIL-3 only real days are read', () {
    expect(parseDay(' 2024-05-17 '), DateTime.utc(2024, 5, 17));
    for (final text in ['2024-5-17', '17.05.2024', '2024-04-31', '2024-13-01', '', '2024-05-17 10:00']) {
      expect(parseDay(text), isNull, reason: text);
    }
  });

  test('14.1 a part of a path is found, with % for any text', () {
    bool fits(String pattern, String path) => PathPattern(pattern).fits(path);
    expect(fits('pet', 'Pictures/My Pets/Birds/a.jpg'), isTrue);
    expect(fits('ÉTÉ', 'Pictures/été/a.jpg'), isTrue);
    expect(fits('p%birds', 'Pictures/My Pets/Birds/a.jpg'), isTrue);
    expect(fits('a.b', 'Pictures/axb/a.jpg'), isFalse);
    expect(fits('pets/', 'Pictures/Pets/Birds/a.jpg'), isTrue);
    expect(fits('pets/', 'Pictures/My Pets/a.jpg'), isFalse);
    expect(fits('/Pictures/Pets/', 'Pictures/Pets/Birds/a.jpg'), isTrue);
    expect(fits('/Pets', 'Pictures/Pets/a.jpg'), isFalse);
  });

  test('FIL-10 the name of an album is its folder, not a part of the name', () {
    const folder = PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 1);
    expect(isNamedFolder(folder, ' pets'), isTrue);
    expect(isNamedFolder(folder, 'pet'), isFalse);
    expect(isNamedFolder(const PhotoFolder(volume: 'primary', path: '', count: 1), ''), isFalse);
  });

  group('8.1 words', () {
    List<String> list(WordCollector collector) => [
      for (final word in collector.words) '${word.isTag ? '*' : ''}${word.text} ${word.count}',
    ];

    test('SEA-8 come from folder and file names by the rules', () {
      expect(wordsOfFolder('DCIM/100ANDRO/Italy 2024-Rome_x/1850/北京'), ['Italy', '2024', 'Rome', '北京']);
      expect(wordsOfFileName('IMG_2024_Été-am.Meer.jpg'), ['Été', 'Meer']);
      expect(wordsOfFileName('.hidden'), ['hidden']);
    });

    test('SEA-5, SEA-9 tags come first, then the most photos; a word counts once per photo', () {
      final collector = WordCollector()
        ..add(folder: 'Pictures/Rome', name: 'rome dog.jpg', tags: ['Cat', 'favorite'])
        ..add(folder: 'Pictures/Rome', name: 'ROME.jpg', tags: ['dog'])
        ..add(folder: 'Pictures/Rome', name: '1.jpg', tags: ['dog', 'Ape']);
      expect(list(collector), ['*dog 3', '*Ape 1', '*Cat 1', 'Pictures 3', 'Rome 3']);
    });

    test('PEO-12 the names of the persons are words as a whole, once per photo', () {
      final collector = WordCollector()
        ..add(folder: 'Pictures', name: '1.jpg', tags: const [], persons: ['Ann Lee', 'Bob'])
        ..add(folder: 'Pictures', name: 'Bob.jpg', tags: const [], persons: ['Bob', 'Bob']);
      expect({for (final word in collector.words) word.text: word.count}, {'Pictures': 2, 'Bob': 2, 'Ann Lee': 1});
    });

    test('SEA-6, SEA-7 the word being typed is completed', () {
      const words = [
        SearchWord('Grand Rome', count: 9, isTag: true),
        SearchWord('romeo', count: 5, isTag: false),
        SearchWord('Rome', count: 3, isTag: false),
        SearchWord('dog', count: 1, isTag: false),
      ];
      List<String> suggested(String text) => [for (final word in suggestedWords(words, text)) word.text];
      expect(suggested('dog RO'), ['romeo', 'Rome', 'Grand Rome']);
      expect(suggested('dog ').length, 4);
      expect(suggested('xyz'), isEmpty);
      expect(withWord('dog ro', 'Rome'), 'dog Rome ');
      expect(withWord('', 'Rome'), 'Rome ');
      expect(searchedWords('  Dog BEACH dog '), ['dog', 'beach']);
    });
  });

  test('HIS-1 the last 8 values, newest first, none twice', () {
    var history = const InputHistory();
    for (var i = 1; i <= 10; i++) {
      history = history.adding('$i');
    }
    history = history.adding(' 5 ').adding(' ');
    expect(history.values, ['5', '10', '9', '8', '7', '6', '4', '3']);
    expect(InputHistory.decode(history.encode()).values, history.values);
    expect(history.removing('10').values, isNot(contains('10')));
    expect(() => InputHistory.decode('[1]'), throwsFormatException);
  });

  test('FOL-2 the tree counts photos with subfolders', () {
    PhotoFolder folder(String volume, String path, int count) => PhotoFolder(volume: volume, path: path, count: count);
    final tree = buildFolderTree([
      folder('ABCD-1234', 'DCIM', 1),
      folder('primary', 'Pictures/Pets', 5),
      folder('primary', 'Pictures/pets/Birds', 4),
      folder('primary', 'Pictures/Friends', 3),
    ]);
    expect([for (final node in tree) node.volume], ['primary', 'ABCD-1234']);
    final pictures = tree.first.children.single;
    expect((pictures.name, pictures.own, pictures.total), ('Pictures', 0, 12));
    expect(
      [for (final node in pictures.children) '${node.name} ${node.own} ${node.total}'],
      ['Friends 3 3', 'Pets 5 9'],
    );
    expect(
      [for (final node in wayTo(tree, volume: 'primary', path: 'pictures/Pets/Birds/x')) node.name],
      ['', 'Pictures', 'Pets', 'Birds'],
    );
  });
}
