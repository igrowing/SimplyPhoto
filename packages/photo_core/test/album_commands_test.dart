import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

PhotoFolder _at(String path, {String volume = 'primary'}) => PhotoFolder(volume: volume, path: path, count: 0);

Matcher get _refuses => throwsA(isA<FolderException>().having((e) => e.problem, 'problem', FolderProblem.name));

void main() {
  const fixed = FixedAlbumId(FixedAlbum.everything);
  const messenger = MessengerAlbumId(Messenger.viber);
  const saved = SavedAlbumId(volume: 'primary', path: 'Pictures/Cats.spalbum');
  final (pets, standard) = (FolderAlbumId(_at('Pictures/Pets')), FolderAlbumId(_at('Pictures')));

  test('COL-14 a command is active only if it works for all selected albums', () {
    expect(commandsFor(const []), isEmpty);
    expect(commandsFor([pets]), AlbumCommand.values.toSet());
    expect(
      commandsFor([pets, FolderAlbumId(_at('Pictures/Friends'))]),
      {...AlbumCommand.values}..remove(AlbumCommand.rename),
    );
    expect(commandsFor(const [fixed]), isEmpty);
    expect(commandsFor([pets, fixed]), isEmpty);
    expect(commandsFor(const [messenger]), {AlbumCommand.hide, AlbumCommand.setFrequent});
    expect(commandsFor(const [saved]), {AlbumCommand.rename, AlbumCommand.delete, AlbumCommand.setFrequent});
    expect(commandsFor([pets, saved]), {AlbumCommand.delete, AlbumCommand.setFrequent});
    expect(commandsFor([standard]), {
      AlbumCommand.copy,
      AlbumCommand.hide,
      AlbumCommand.delete,
      AlbumCommand.setFrequent,
    });
    expect(commandsFor([FolderAlbumId(_at(''))]), isNot(contains(AlbumCommand.copy)));
  });

  test('SEA-20 albums are found by parts of their name', () {
    expect(isAlbumFound('Café Trip 2024', 'cafe 24'), isTrue);
    expect(isAlbumFound('Café Trip 2024', 'trip rome'), isFalse);
    expect(isAlbumFound('Pets', ' '), isTrue);
  });

  test('OPS-25 an album keeps its name inside another folder, and never goes into itself', () {
    expect(folderInside(_at('Pictures/Pets'), _at('Pictures/Flowers')).path, 'Pictures/Pets/Flowers');
    expect(folderInside(_at(''), _at('Pictures/Flowers')).path, 'Flowers');
    final card = folderInside(_at('DCIM', volume: 'abcd'), _at('Pictures/Flowers'), name: 'Flowers(1)');
    expect((card.volume, card.path), ('abcd', 'DCIM/Flowers(1)'));
    expect(() => folderInside(_at('pictures/pets/birds'), _at('Pictures/Pets')), _refuses);
    expect(() => folderInside(_at('Pictures/Pets'), _at('Pictures/Pets')), _refuses);
    expect(() => folderInside(_at('Pictures'), _at('')), _refuses);
    // On another storage there is no such folder yet.
    expect(folderInside(_at('Pictures/Pets', volume: 'abcd'), _at('Pictures/Pets')).path, 'Pictures/Pets/Pets');
  });

  test('FOL-16 folders without photos of their own are those above others', () {
    PhotoFolder filled(String path) => PhotoFolder(volume: 'primary', path: path, count: 1);
    final above = foldersAbove([filled('Pictures/Pets'), filled('Pictures/Pets/Birds'), filled('Download')]);
    expect([for (final folder in above) folder.path], ['', 'Pictures']);
  });
}
