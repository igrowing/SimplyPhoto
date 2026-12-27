import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app_photo_commands.dart';
import 'package:simplyphoto/app/app_photo_views.dart';
import 'package:simplyphoto/app/filter_screens.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/map_memory_store.dart';
import 'package:simplyphoto/shared/photo_preview.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/tag_list.dart';
import 'package:simplyphoto/shared/task_queue.dart';
import 'package:simplyphoto/shared/word_list.dart';

import '../fakes.dart';

void main() {
  late FakePhotos photos;
  late AppPhotoViews views;
  late PhotoFilter active;
  late BuildContext screen;

  Future<void> start(WidgetTester tester) async {
    photos = _TwoFilters();
    photos.metadata[2] = const PhotoMetadata(latitude: 43.32, longitude: 11.33);
    active = const PhotoFilter();
    final store = MemorySettings();
    final settings = await AppSettings.load(store);
    final places = FakePlaces();
    final notice = FakeNotice();
    final services = AppServices(
      photos: photos,
      settings: store,
      access: FakeAccess(fullAccess),
      updateLibrary: () async {},
      appSettings: settings,
      actions: FakeActions(),
      openVideo: (_) async => FakeVideo(),
      stars: PhotoStars(photos),
      tasks: TaskQueue(notice),
      notice: notice,
      tagList: TagList(photos: photos, store: store, file: MemoryFile()),
      words: WordList(photos),
      histories: InputHistories(store),
      places: places,
      addresses: AddressLookup(photos: photos, service: FakeAddresses(), settings: settings, places: places),
      location: FakeLocation(),
      map: FakeMap(),
      mapMemory: MapMemoryStore(store),
    );
    late final AppPhotoCommands commands;
    late final FilterScreens filters;
    views = AppPhotoViews(
      services: services,
      commands: () => commands,
      filters: () => filters,
      activeFilter: () => active,
      onSettings: () {},
    );
    commands = AppPhotoCommands(
      services: services,
      askForFiles: () async => true,
      screen: () => screen,
      onSettings: () {},
      onHidden: () async {},
      views: () => views,
    );
    filters = FilterScreens(
      services: services,
      commands: commands,
      askForFiles: () async => true,
      onSettings: () {},
      views: () => views,
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              screen = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
  }

  /// The menu's lines as "name number".
  List<String> lines(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      if ((tile.title, tile.trailing) case (Text(data: final name?), Text(data: final number?))) '$name $number',
  ];

  Future<void> choose(WidgetTester tester) async {
    views.choose(screen, const PhotoFilter(withTags: ['Pets']), title: 'Pets').ignore();
    await tester.pumpAndSettle();
  }

  testWidgets('FOL-14 gallery, map and viewer are offered with the number of photos', (tester) async {
    await start(tester);
    await choose(tester);
    expect(lines(tester), ['Gallery 3', 'Map 1', 'Full screen 3']);
    await tester.tap(find.text('Gallery'));
    await tester.pumpAndSettle();
    expect(find.text('Pets (3)'), findsOneWidget);
  });

  testWidgets('FOL-15 the filter in use is offered too, if that makes a difference', (tester) async {
    await start(tester);
    active = const PhotoFilter(words: 'cat');
    await choose(tester);
    expect(lines(tester), ['Gallery 3', 'Map 1', 'Full screen 3', 'Gallery 2', 'Map 1', 'Full screen 2']);
    await tester.tap(find.text('Gallery').last);
    await tester.pumpAndSettle();
    expect(find.text('Pets (2)'), findsOneWidget);
  });

  testWidgets('FOL-15 a filter without common photos, or with all of them, is not offered', (tester) async {
    await start(tester);
    active = const PhotoFilter(words: 'nothing');
    await choose(tester);
    expect(lines(tester), hasLength(3));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    active = const PhotoFilter(words: 'all');
    await choose(tester);
    expect(lines(tester), hasLength(3));
  });

  testWidgets('EDT-8 the position of another photo is taken with one tap', (tester) async {
    await start(tester);
    (double, double)? position;
    views.pickPositionOfPhoto(screen).then((value) => position = value).ignore();
    await tester.pumpAndSettle();
    expect(photos.sources.whereType<FilteredPhotos>().last.filter, withPosition);
    expect(find.text('Slideshow'), findsNothing);
    await tester.tap(find.byType(PhotoPreview).at(1));
    await tester.pumpAndSettle();
    expect(position, (43.32, 11.33));
  });
}

/// "Pets" are 1, 2, 3 and "cat" is 2, 3, 4.
class _TwoFilters extends FakePhotos {
  _TwoFilters() : super(9);

  @override
  Future<PhotoList> photos(PhotoSource source, SortOrder order) {
    if (source case FilteredPhotos(:final filter)) {
      filtered = switch (filter.words) {
        'cat' => [2, 3, 4],
        'nothing' => [8],
        'all' => [1, 2, 3, 4],
        _ => [1, 2, 3],
      };
    }
    return super.photos(source, order);
  }
}
