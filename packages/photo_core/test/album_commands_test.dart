import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

PhotoFolder _at(String path, {String volume = 'primary'}) => PhotoFolder(volume: volume, path: path, count: 0);

Matcher get _refuses => throwsA(isA<FolderException>().having((e) => e.problem, 'problem', FolderProblem.name));

void main() {
  const fixed = FixedAlbumId(FixedAlbum.everything);
  const bin = FixedAlbumId(FixedAlbum.recycleBin);
  const messenger = MessengerAlbumId(Messenger.viber);
  const saved = SavedAlbumId(volume: 'primary', path: 'Pictures/Cats.spalbum');
  final (pets, standard) = (FolderAlbumId(_at('Pictures/Pets')), FolderAlbumId(_at('Pictures')));

  test('COL-14 a command is active only if it works for all selected albums', () {
    expect(commandsFor(const []), isEmpty);
    expect(
      commandsFor([pets]),
      {...AlbumCommand.values}..removeAll([AlbumCommand.chooseFace, AlbumCommand.merge, AlbumCommand.scatter]),
    );
    expect(
      commandsFor([pets, FolderAlbumId(_at('Pictures/Friends'))]),
      {...AlbumCommand.values}
        ..removeAll([AlbumCommand.rename, AlbumCommand.chooseFace, AlbumCommand.merge, AlbumCommand.scatter]),
    );
    expect(commandsFor(const [fixed]), {AlbumCommand.slideshow, AlbumCommand.showInMap});
    expect(commandsFor([pets, fixed]), {AlbumCommand.slideshow, AlbumCommand.showInMap});
    expect(commandsFor(const [bin]), isEmpty);
    expect(commandsFor([pets, bin]), isEmpty);
    expect(commandsFor(const [messenger]), {
      AlbumCommand.hide,
      AlbumCommand.setFrequent,
      AlbumCommand.slideshow,
      AlbumCommand.showInMap,
    });
    expect(commandsFor(const [saved]), {
      AlbumCommand.rename,
      AlbumCommand.delete,
      AlbumCommand.setFrequent,
      AlbumCommand.slideshow,
      AlbumCommand.showInMap,
    });
    expect(commandsFor([pets, saved]), {
      AlbumCommand.delete,
      AlbumCommand.setFrequent,
      AlbumCommand.slideshow,
      AlbumCommand.showInMap,
    });
    expect(commandsFor([standard]), {
      AlbumCommand.copy,
      AlbumCommand.hide,
      AlbumCommand.delete,
      AlbumCommand.setFrequent,
      AlbumCommand.slideshow,
      AlbumCommand.showInMap,
    });
    // PEO-9, PEO-20, PEO-24: together with others too, but only one can be renamed or get another face, and only
    // persons merged.
    const ann = PersonAlbumId(1);
    const bob = PersonAlbumId(2);
    expect(commandsFor(const [ann]), {
      AlbumCommand.hide,
      AlbumCommand.rename,
      AlbumCommand.chooseFace,
      AlbumCommand.scatter,
      AlbumCommand.slideshow,
      AlbumCommand.showInMap,
    });
    expect(commandsFor(const [ann, bob]), {
      AlbumCommand.hide,
      AlbumCommand.merge,
      AlbumCommand.scatter,
      AlbumCommand.slideshow,
      AlbumCommand.showInMap,
    });
    expect(commandsFor([pets, ann]), {AlbumCommand.hide, AlbumCommand.slideshow, AlbumCommand.showInMap});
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

  group('FOL-16 destinations without photos of their own', () {
    PhotoFolder filled(String path, {String volume = 'primary'}) => PhotoFolder(volume: volume, path: path, count: 1);
    List<String> offered(
      List<PhotoFolder> folders, {
      LibraryOptions options = const LibraryOptions(),
      AlbumChoices choices = const AlbumChoices(),
    }) => [for (final folder in emptyDestinations(folders, options: options, choices: choices)) folder.path];

    test('are those above albums and the ones every phone has, never the root', () {
      expect(offered([]), ['DCIM', 'Movies', 'Pictures']);
      expect(offered([filled('Videos/Trips/2024'), filled('Pictures/Pets'), filled('Pictures/Pets/Birds')]), [
        'DCIM',
        'Movies',
        'Pictures',
        'Videos',
        'Videos/Trips',
      ]);
      expect(offered([filled('Trips/Rome', volume: '1234-5678')]), ['DCIM', 'Movies', 'Pictures', 'Trips']);
    });

    test('leave out folders with photos, of messengers and hidden ones', () {
      expect(offered([filled('Pictures'), filled('movies')]), ['DCIM']);
      expect(offered([filled('WhatsApp/Media/WhatsApp Images')]), ['DCIM', 'Movies', 'Pictures']);
      final pictures = _at('Pictures');
      final hidden = const LibraryOptions().withHidden(FolderAlbumId(pictures), isHidden: true);
      expect(offered([filled('Pictures/Pets')], options: hidden), ['DCIM', 'Movies']);
      final gone = const AlbumChoices().withHiddenFromAll(_at('Movies'), isHidden: true);
      expect(offered([], choices: gone), ['DCIM', 'Pictures']);
    });
  });
}
