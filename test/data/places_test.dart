import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/data/place_service.dart';
import 'package:simplyphoto/platform/metadata_files.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:sqlite_async/sqlite_async.dart';

import '../fakes.dart';

const _everything = AlbumPhotos(FixedAlbumId(FixedAlbum.everything));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('library', () {
    late Directory folder;
    late SqliteDatabase db;
    late FakeIndex index;
    late FakePlaces places;
    late LibraryUpdater updater;
    late LibraryRepository photos;

    /// Positions of the photos in the library, which get the numbers 1, 2 and so on.
    Future<void> fill(List<(double, double)?> positions, {bool isVideo = false}) async {
      index.rows = [
        for (var i = 0; i < positions.length; i++)
          mediaRow(
            i + 1,
            'Pictures/$i.${isVideo ? 'mp4' : 'jpg'}',
            modified: 10 - i,
            isVideo: isVideo,
            mimeType: isVideo ? 'video/mp4' : 'image/jpeg',
          ),
      ];
      updater = LibraryUpdater(
        db: db,
        index: index,
        access: FakeAccess(fullAccess),
        bin: const OwnRecycleBin(),
        places: places,
        readFiles: (paths) async => [
          for (final path in paths)
            switch (positions[int.parse(p.basenameWithoutExtension(path))]) {
              null => const MetadataFound(PhotoMetadata()),
              (final latitude, final longitude) => MetadataFound(
                PhotoMetadata(latitude: latitude, longitude: longitude),
              ),
            },
        ],
      );
      photos = LibraryRepository(
        db: db,
        index: index,
        updater: updater,
        recycleBin: const OwnRecycleBin(),
        places: places,
        readCameraData: (_) async => const CameraData(),
      );
      await updater.update();
    }

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('simplyphoto_test');
      db = await openLibraryDatabase(p.join(folder.path, 'library.db'), onRebuilt: () => fail('not damaged'));
      index = FakeIndex();
      places = FakePlaces();
    });

    tearDown(() async {
      await photos.dispose();
      await updater.dispose();
      await db.close();
      await folder.delete(recursive: true);
    });

    Future<List<int>> found(PhotoFilter filter) async =>
        [...(await photos.photos(FilteredPhotos(filter), SortOrder.initial)).ids]..sort();

    Future<String?> addressOf(int id) async => (await photos.details(PhotoId(id)))?.address;

    test('AUT-19, AUT-26 every photo with a position gets its town, and is not asked for again', () async {
      await fill([(43.3, 11.3), (41.9, 12.5), (0, 20), null]);
      expect(places.asked, ['towns 3']);
      expect((await photos.details(const PhotoId(1)))?.place?.parts, ['Siena', 'Tuscany', 'Italy']);
      expect((await photos.details(const PhotoId(3)))?.place, isNull);
      expect((await photos.details(const PhotoId(4)))?.place, isNull);
      await updater.update();
      expect(places.asked, ['towns 3']);
      places.list = 'two';
      await updater.update();
      expect(places.asked, ['towns 3', 'towns 3'], reason: 'another list has other numbers');
    });

    test('AUT-21, SEA-2 places are found in the language of the user and in English', () async {
      await fill([(43.3, 11.3), (41.9, 12.5), null]);
      expect(await found(const PhotoFilter(words: 'tusc')), [1]);
      places.language = 'it';
      await pumpEventQueue();
      expect(await found(const PhotoFilter(words: 'roma lazio')), [2]);
      expect(await found(const PhotoFilter(words: 'rome')), [2]);
      expect((await photos.searchWords()).map((word) => (word.text, word.count)), contains(('Italia', 1)));
    });

    test('GAL-16, GAL-17 the label of the place has the known name and starts no lookup', () async {
      await fill([(43.3, 11.3), (0, 20)]);
      places.asked.clear();
      Future<PlaceValue?> label(int id) async => switch (await photos.sortValue(PhotoId(id), SortField.place)) {
        final PlaceValue value => value,
        _ => null,
      };
      expect((await label(1))?.name, 'Siena, Tuscany');
      expect((await label(2))?.name, isNull);
      expect((await label(2))?.longitude, 20);
      await photos.saveAddress(const PhotoId(1), 'Via Roma 12');
      expect((await label(1))?.name, 'Via Roma 12, Siena');
      expect(places.asked, isEmpty);
    });

    test('AUT-24 an address is used for photos within 30 m, found by the search and can be deleted', () async {
      // About 22 m and 45 m to the north.
      await fill([(43.3, 11.3), (43.3002, 11.3), (43.3004, 11.3), null]);
      expect(await photos.hasAddresses(), isFalse);
      await photos.saveAddress(const PhotoId(1), 'Via Roma 12');
      expect([for (var id = 1; id <= 4; id++) await addressOf(id)], ['Via Roma 12', 'Via Roma 12', null, null]);
      expect(await found(const PhotoFilter(words: 'roma 12')), [1, 2]);
      expect(await photos.hasAddresses(), isTrue);
      await photos.saveAddress(const PhotoId(3), 'Via Roma 20');
      expect(await addressOf(2), 'Via Roma 12', reason: 'it had one');
      await photos.saveAddress(const PhotoId(4), 'Nowhere');
      expect(await addressOf(4), isNull);
      await photos.deleteAddresses();
      expect([for (var id = 1; id <= 3; id++) await addressOf(id)], [null, null, null]);
    });

    test('AUT-24 a photo added later uses a known address nearby', () async {
      await fill([(43.3, 11.3), (43.4, 11.3)]);
      await photos.saveAddress(const PhotoId(1), 'Via Roma 12');
      await db.execute('UPDATE photo SET latitude = 43.3001 WHERE id = 2');
      expect(await addressOf(2), 'Via Roma 12');
    });

    test('AUT-19 another position has another town and no address any more', () async {
      // The values of a video stay in the library.
      await fill([null], isVideo: true);
      Future<void> moveTo(double latitude, double longitude) =>
          photos.changeMetadata(const [PhotoId(1)], MetadataChange(position: (place: (latitude, longitude))));
      await moveTo(43.3, 11.3);
      await photos.saveAddress(const PhotoId(1), 'Via Roma 12');
      await photos.changeMetadata(const [PhotoId(1)], const MetadataChange(title: TextChange('Sea')));
      expect(await addressOf(1), 'Via Roma 12');
      await moveTo(41.9, 12.5);
      await updater.update();
      final details = await photos.details(const PhotoId(1));
      expect((details?.place?.town, details?.address), ('Rome', null));
    });

    test('MAP-6, MAP-10 positions of all photos, of a filter and of chosen ones', () async {
      await fill([(43.3, 11.3), (41.9, 12.5), null]);
      expect((await photos.positions(_everything)).ids, [1, 2]);
      final some = await photos.positions(const FilteredPhotos(PhotoFilter(words: 'siena')));
      expect((some.ids.single, some.latitudes.single, some.longitudes.single), (1, 43.3, 11.3));
      final chosen = ChosenPhotos((await photos.positions(_everything)).ids.sublist(1));
      expect((await photos.positions(chosen)).ids, [2]);
      expect((await photos.photos(chosen, SortOrder.initial)).ids, [2]);
    });
  });

  group('place list', () {
    test('MAP-13, AUT-26 answers from an isolate of its own, and again after it was idle', () async {
      final service = PlaceService(language: 'de-DE', idleTime: Duration.zero);
      addTearDown(service.dispose);
      expect(await service.stamp(), matches(r'^\d{4}-\d\d-\d\d$'));
      expect((await service.search('munich', limit: 6)).first.names.parts, ['München', 'Bayern', 'Deutschland']);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      service.language = 'it';
      final photos = await service.nearestTowns(
        PhotoPositions(
          ids: Int64List.fromList([1, 2]),
          latitudes: Float64List.fromList([43.32, 0]),
          longitudes: Float64List.fromList([11.33, -30]),
        ),
      );
      expect(photos.last, isNull);
      final siena = photos.first ?? fail('Siena is a town');
      expect((await service.namesOfTowns([siena])).single.parts, ['Siena', 'Toscana', 'Italia']);
      expect((await service.namesOfTowns([siena], isEnglish: true)).single.country, 'Italy');
      await expectLater(service.namesOfTowns([-5]), throwsStateError);
    });
  });
}
