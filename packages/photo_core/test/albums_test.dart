import 'package:photo_core/photo_core.dart';
import 'package:test/test.dart';

PhotoFolder folder(String path, {String volume = 'primary'}) => PhotoFolder(volume: volume, path: path, count: 0);

var _id = 0;

FolderContent content(
  String path,
  int images, {
  int videos = 0,
  int time = 0,
  int bytes = 0,
  String volume = 'primary',
}) {
  CoverPhoto photo(PhotoKind kind, int number) =>
      CoverPhoto(PhotoEntry(id: PhotoId(++_id), kind: kind, modified: 0, duration: null), time - number);
  return FolderContent(
    folder: folder(path, volume: volume),
    images: images,
    videos: videos,
    bytes: bytes,
    cover: [
      for (var i = 0; i < images && i < coverSize; i++) photo(PhotoKind.image, i),
      for (var i = 0; i < videos && i < coverSize; i++) photo(PhotoKind.video, i),
    ],
  );
}

void main() {
  const options = LibraryOptions();

  AlbumBoard board(
    List<FolderContent> contents, {
    LibraryOptions options = options,
    AlbumChoices choices = const AlbumChoices(),
  }) => arrangeAlbums(contents, options: options, choices: choices);

  List<String> names(List<Album> albums) => [
    for (final album in albums) '${album.name.isEmpty ? album.id.key : album.name} ${album.count}',
  ];

  test('COL-9 albums are flat: the example of the requirements', () {
    final found = board([
      content('Pictures/Friends', 3, time: 5),
      content('Pictures/Pets', 5, time: 4),
      content('Pictures/Pets/Birds', 4, time: 3),
      content('Pictures/Flowers/Field', 6, time: 2),
      content('Pictures/Flowers/Orchids', 10, time: 1),
    ]);
    expect(names(found.other), ['fixed:everything 28', 'Friends 3', 'Pets 5', 'Birds 4', 'Field 6', 'Orchids 10']);
    expect(names(found.frequent), ['fixed:allPhotos 28']);
  });

  test('COL-5, COL-6, COL-8 the parts and their order, without empty albums', () {
    final found = board([
      content('Pictures/Pets', 1, videos: 2, time: 9),
      content('Pictures/Signal', 1),
      content('WhatsApp/Media/WhatsApp Images', 2),
      content('Download', 1),
    ], choices: const AlbumChoices(frequent: ['folder:primary:download', 'folder:primary:gone']));
    expect(names(found.frequent), ['WhatsApp 2', 'Signal 1', 'fixed:allPhotos 5', 'fixed:allVideos 2', 'Download 1']);
    expect(names(found.other), ['fixed:everything 7', 'Pets 3']);
    expect(board([]).frequent, isEmpty);
    expect(board([]).other, isEmpty);
  });

  test('COL-6 Favourites come first and Tagged after the messengers, both only if they hold photos', () {
    PhotoGroup group(int images) => PhotoGroup(images: images, videos: 0, bytes: 0, cover: const []);
    final contents = [content('Pictures/Signal', 1), content('Pictures/Pets', 3)];
    List<String> frequent(int favourites, int tagged) => names(
      arrangeAlbums(
        contents,
        options: options,
        choices: const AlbumChoices(),
        favourites: group(favourites),
        tagged: group(tagged),
      ).frequent,
    );
    expect(frequent(2, 3), ['fixed:favourites 2', 'Signal 1', 'fixed:tagged 3', 'fixed:allPhotos 4']);
    expect(frequent(0, 0), ['Signal 1', 'fixed:allPhotos 4']);
  });

  test('COL-3 a tile shows the 4 newest photos of all its folders', () {
    final found = board([
      content('Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images', 9, time: 100),
      content('Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video/Sent', 0, videos: 1, time: 99),
    ]);
    final whatsApp = found.frequent.first;
    expect(whatsApp.cover, hasLength(4));
    expect(whatsApp.cover.where((entry) => entry.kind == PhotoKind.video), hasLength(1));
    expect(whatsApp.newest, 100);
  });

  test('COL-4 the parent folder is added if two folders have the same name', () {
    final found = board([
      content('Pictures/Rome', 1, time: 9),
      content('DCIM/Rome', 1, time: 8),
      content('DCIM/Rome', 1, time: 7, volume: '1234-ABCD'),
      content('Pictures/Oslo', 1, time: 6),
    ]);
    expect(found.other.skip(1).map((album) => album.name), [
      'Pictures/Rome',
      'DCIM/Rome',
      '1234-ABCD/DCIM/Rome',
      'Oslo',
    ]);
  });

  test('COL-7 messengers are recognized by their folders, but not their stickers', () {
    expect(messengerOf('Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images/Sent'), Messenger.whatsApp);
    expect(messengerOf('whatsapp/media/whatsapp video'), Messenger.whatsApp);
    expect(messengerOf('WhatsApp/Media/WhatsApp Stickers'), isNull);
    expect(
      messengerOf('Android/media/com.whatsapp.w4b/WhatsApp Business/Media/WhatsApp Business Images'),
      Messenger.whatsAppBusiness,
    );
    expect(messengerOf('Pictures/Telegram'), Messenger.telegram);
    expect(messengerOf('Pictures/Telegraph'), isNull);
    expect(messengerOf('Pictures/Viber'), Messenger.viber);
    expect(messengerOf('Pictures/My/Signal'), isNull);
  });

  test('COL-10 an album is in one part only, an excluded messenger goes to the others and back', () {
    final contents = [content('Pictures/Signal', 1), content('Pictures/Pets', 1)];
    const signal = MessengerAlbumId(Messenger.signal);
    final pets = FolderAlbumId(folder('Pictures/Pets'));
    final moved = const AlbumChoices()
        .withFrequent(signal, isFrequent: false)
        .withFrequent(pets, isFrequent: true)
        .withFrequent(pets, isFrequent: true);
    final found = board(contents, choices: moved);
    expect(names(found.frequent), ['fixed:allPhotos 2', 'Pets 1']);
    expect(names(found.other), ['fixed:everything 2', 'Signal 1']);
    final back = moved.withFrequent(signal, isFrequent: true).withFrequent(pets, isFrequent: false);
    expect(names(board(contents, choices: back).frequent), ['Signal 1', 'fixed:allPhotos 2']);
  });

  test('COL-19 sorts the others by date, name, number and size, the same choice again reverses', () {
    final contents = [
      content('Pictures/b', 1, time: 3, bytes: 5),
      content('Pictures/A', 3, time: 1, bytes: 9),
      content('Pictures/c', 2, time: 2, bytes: 1),
    ];
    String by(AlbumOrder order) =>
        board(contents, choices: const AlbumChoices().ordered(order)).other.skip(1).map((album) => album.name).join();
    expect(by(AlbumOrder.initial), 'bcA');
    expect(by(AlbumOrder.initial.choose(AlbumField.date)), 'Acb');
    final name = AlbumOrder.initial.choose(AlbumField.name);
    expect((by(name), by(name.choose(AlbumField.name))), ('Abc', 'cbA'));
    expect(by(name.choose(AlbumField.number)), 'Acb');
    expect(by(name.choose(AlbumField.size)), 'Abc');
  });

  test('CAM-6 a folder of the Camera tab has no tile, until it is removed from there', () {
    final contents = [content('DCIM/Camera', 2), content('Pictures/Pets', 1)];
    expect(names(board(contents).other), ['fixed:everything 3', 'Pets 1']);
    final without = options.withCameraFolder(folder('DCIM/Camera'), isIncluded: false);
    expect(names(board(contents, options: without).other), contains('Camera 2'));
  });

  test('COL-22 a created album has a tile while empty, and counts as new', () {
    final choices = const AlbumChoices().withCreated(folder('Pictures/New'), 50);
    final contents = [content('Pictures/Pets', 1, time: 9)];
    expect(names(board(contents, choices: choices).other), ['fixed:everything 1', 'New 0', 'Pets 1']);
    contents.add(content('Pictures/New', 2, time: 60));
    expect(names(board(contents, choices: choices).other), ['fixed:everything 3', 'New 2', 'Pets 1']);
    expect(choices.withoutCreated(folder('pictures/new')).created, isEmpty);
  });

  test('COL-13 hiding covers a folder without its subfolders, and all folders of a messenger', () {
    final pets = options
        .withHidden(FolderAlbumId(folder('Pictures/Pets')), isHidden: true)
        .withHidden(const MessengerAlbumId(Messenger.whatsApp), isHidden: true);
    expect(pets.isHidden(folder('pictures/pets')), isTrue);
    expect(pets.isHidden(folder('Pictures/Pets/Birds')), isFalse);
    expect(pets.isHidden(folder('WhatsApp/Media/WhatsApp Video')), isTrue);
    final again = LibraryOptions.decode(pets.encode());
    expect(again, pets);
    expect(again.withHidden(FolderAlbumId(folder('Pictures/Pets')), isHidden: false).hiddenFolders, isEmpty);
    expect(() => options.withHidden(const FixedAlbumId(FixedAlbum.everything), isHidden: true), throwsArgumentError);
  });

  test('library options of version 1 are still read, damaged ones are refused', () {
    const old = '{"version":1,"showVideos":false,"addedCameraFolders":["primary:a"],"removedCameraFolders":[]}';
    expect(LibraryOptions.decode(old), const LibraryOptions(showVideos: false, addedCameraFolders: {'primary:a'}));
    for (final text in [
      old.replaceFirst('1', '2'),
      old.replaceFirst('1', '3'),
      '[]',
      const LibraryOptions().encode().replaceFirst('"hiddenMessengers":[]', '"hiddenMessengers":["pigeon"]'),
    ]) {
      expect(() => LibraryOptions.decode(text), throwsFormatException);
    }
  });

  test('album choices survive a restart, damaged ones are refused', () {
    final choices = const AlbumChoices()
        .ordered(const AlbumOrder(AlbumField.size, descending: false))
        .withFrequent(FolderAlbumId(folder('Pictures/Pets')), isFrequent: true)
        .withFrequent(const MessengerAlbumId(Messenger.viber), isFrequent: false)
        .withCreated(folder('Pictures/New'), 7)
        .withHiddenFromAll(const PhotoFolder(volume: 'primary', path: 'Pictures/Old', count: 12), isHidden: true);
    final again = AlbumChoices.decode(choices.encode());
    expect(again.encode(), choices.encode());
    expect(again.hiddenFromAll.single.count, 12);
    for (final text in [
      '{}',
      choices.encode().replaceFirst('size', 'taste'),
      choices.encode().replaceFirst('7', '"7"'),
    ]) {
      expect(() => AlbumChoices.decode(text), throwsFormatException);
    }
  });

  test('COL-12 after a rename all choices follow, also those of subfolders', () {
    final (from, to) = (folder('Pictures/Pets'), folder('Pictures/Animals'));
    final choices = const AlbumChoices()
        .withFrequent(FolderAlbumId(folder('Pictures/Pets/Birds')), isFrequent: true)
        .withFrequent(FolderAlbumId(folder('Pictures/Petshop')), isFrequent: true)
        .withCreated(from, 1)
        .renamed(from, to);
    expect(choices.frequent, ['folder:primary:pictures/animals/birds', 'folder:primary:pictures/petshop']);
    expect(choices.created.single.folder.path, 'Pictures/Animals');
    final renamed = const LibraryOptions(addedCameraFolders: {'primary:pictures/pets'})
        .withHidden(FolderAlbumId(folder('Pictures/Pets/Birds')), isHidden: true)
        .renamed(from, to);
    expect(renamed.addedCameraFolders, {'primary:pictures/animals'});
    expect(renamed.hiddenFolders.single.path, 'Pictures/Animals/Birds');
  });

  test('COL-22 names that cannot be used are refused', () {
    for (final name in ['Rome', 'Été 2024', 'חופש', 'a.b', "Mum's 60th & more"]) {
      expect(isAllowedFolderName(name), isTrue, reason: name);
    }
    for (final name in ['', ' a', 'a ', 'a/b', 'a:b', 'a?', '.hidden', '..', 'a.', 'Thumbnails', 'x' * 256]) {
      expect(isAllowedFolderName(name), isFalse, reason: name);
    }
  });

  test('13.2 a rename accepts a name or a path', () {
    final pets = folder('Pictures/Pets');
    expect(renamedPath(pets, ' Animals '), 'Pictures/Animals');
    expect(renamedPath(folder('Pets'), 'Animals'), 'Animals');
    expect(renamedPath(pets, '/DCIM/Animals/'), 'DCIM/Animals');
    for (final text in ['', '/', 'Pictures/Pets/Inside', 'a/../b', 'Pictures/.x', 'Android/data/x']) {
      expect(() => renamedPath(pets, text), throwsA(isA<FolderException>()), reason: text);
    }
  });

  test('COL-23 is not offered for the folders of the system', () {
    for (final path in [
      '',
      'Pictures',
      'dcim',
      'DCIM/Camera',
      'Download',
      'DCIM/Screenshots',
      'Pictures/Screenshots',
    ]) {
      expect(canHideFromAllApps(folder(path)), isFalse, reason: path);
    }
    expect(canHideFromAllApps(folder('Pictures/Pets')), isTrue);
    expect(isFolderIn(folder('Pictures/Pets/Birds'), folder('pictures/pets')), isTrue);
    expect(isFolderIn(folder('Pictures/Petshop'), folder('Pictures/Pets')), isFalse);
  });

  test('GAL-37 the photos begin below a heading', () {
    const grid = GridGeometry(width: 100, columns: 2, gap: 0, top: 30);
    expect((grid.topOf(0), grid.topOf(2), grid.heightOf(4)), (30, 80, 130));
    expect(grid.indexAt(x: 0, y: 10, count: 4), 0);
    expect(grid.indexAt(x: 60, y: 85, count: 4), 3);
  });

  test('COL-8, ALB-3 a saved album is sorted among the folders and can move to "Frequently used"', () {
    const id = SavedAlbumId(volume: 'primary', path: 'DCIM/Camera/Best.spalbum');
    const saved = SavedAlbum(id: id, filter: PhotoFilter(minRating: 5), order: SortOrder.initial, created: 7);
    AlbumBoard arrange(AlbumChoices choices) => arrangeAlbums(
      const [],
      options: const LibraryOptions(),
      choices: choices,
      saved: const [(saved, PhotoGroup.empty)],
    );
    final album = arrange(const AlbumChoices()).other.single;
    expect((album.name, album.count, album.newest, album.saved), ('Best', 0, 7, saved));
    final moved = const AlbumChoices().withFrequent(id, isFrequent: true);
    expect(arrange(moved).frequent.single.id, id);
    const renamed = SavedAlbumId(volume: 'primary', path: 'DCIM/Camera/Top.spalbum');
    expect(moved.savedMoved(id, renamed).frequent, [renamed.key]);
    expect(moved.savedMoved(id, null).frequent, isEmpty);
  });

  test('ALB-7, COL-19 the recycle bin is last in every order, and not there when empty', () {
    final contents = [content('Pictures/Pets', 1, time: 1), content('Pictures/Trip', 3, time: 9)];
    const bin = PhotoGroup(images: 7, videos: 2, bytes: 5000, cover: []);
    for (final field in AlbumField.values) {
      for (final descending in [true, false]) {
        final choices = const AlbumChoices().ordered(AlbumOrder(field, descending: descending));
        final found = arrangeAlbums(contents, options: options, choices: choices, bin: bin);
        expect(
          (found.other.last.id, found.other.last.count, found.other.last.bytes),
          (const FixedAlbumId(FixedAlbum.recycleBin), 9, 5000),
        );
      }
    }
    expect(names(board(contents).other), isNot(contains(startsWith('fixed:recycleBin'))));
  });
}
