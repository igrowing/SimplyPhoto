import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/data/place_service.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/address_service.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/pinning_service.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/platform/text_file.dart';
import 'package:simplyphoto/platform/video_playback.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/map_memory_store.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/tag_list.dart';
import 'package:simplyphoto/shared/task_queue.dart';
import 'package:simplyphoto/shared/word_list.dart';

/// The long-lived services of the app. Created once, at the start, and handed down through constructors.
class AppServices {
  /// Creates the services. Tests pass their own.
  const AppServices({
    required this.photos,
    required this.settings,
    required this.access,
    required this.updateLibrary,
    required this.appSettings,
    required this.actions,
    required this.openVideo,
    required this.stars,
    required this.tasks,
    required this.notice,
    required this.tagList,
    required this.words,
    required this.histories,
    required this.places,
    required this.addresses,
    required this.location,
    required this.map,
    required this.mapMemory,
    required this.pinned,
    this.accentColor,
    this.wasRebuilt = false,
  });

  /// All photos.
  final PhotoRepository photos;

  /// Remembered values.
  final SettingsStore settings;

  /// Permissions.
  final AccessService access;

  /// Picks up changes by other apps (STA-4).
  final AsyncCallback updateLibrary;

  /// The values of the settings screen.
  final AppSettings appSettings;

  /// Hands photos to other apps and the system.
  final PhotoActions actions;

  /// Opens videos.
  final VideoOpener openVideo;

  /// The star of each photo.
  final PhotoStars stars;

  /// Long tasks.
  final TaskQueue tasks;

  /// The notification of long tasks.
  final TaskNotice notice;

  /// The tags the user can choose from.
  final TagList tagList;

  /// The words of the library for the search.
  final WordList words;

  /// What was typed into text fields.
  final InputHistories histories;

  /// The place list.
  final PlaceFinder places;

  /// Looks up street and number.
  final AddressLookup addresses;

  /// Finds the user on the map.
  final LocationService location;

  /// Draws the map images.
  final MapSurface map;

  /// What the map picker remembers.
  final MapMemoryStore mapMemory;

  /// Whether the app is pinned.
  final PinnedMode pinned;

  /// Colour of the system, `null` if it has none (LOK-1).
  final int? accentColor;

  /// Whether a damaged library was just replaced (LIB-18).
  final bool wasRebuilt;

  /// Opens the library and creates the services for Android.
  static Future<AppServices> open() async {
    final index = AndroidMediaIndex();
    const access = AndroidAccessService();
    var wasRebuilt = false;
    final (folder, accent, hasBin) = await (libraryFolder(), systemAccentColor(), index.hasRecycleBin()).wait;
    final bin = hasBin ? SystemRecycleBin(index) : const OwnRecycleBin();
    final database = await openLibraryDatabase(p.join(folder, 'library.db'), onRebuilt: () => wasRebuilt = true);
    final store = DatabaseSettingsStore(database);
    final settings = await AppSettings.load(store);
    // The language of the app, not only of those it is translated to: the place list knows more (AUT-21).
    String language() => settings.language ?? PlatformDispatcher.instance.locale.toLanguageTag();
    final places = PlaceService(language: language());
    void useLanguage() => places.language = language();
    settings.addListener(useLanguage);
    WidgetsBinding.instance.addObserver(_LocaleObserver(useLanguage));
    final updater = LibraryUpdater(db: database, index: index, access: access, bin: bin, places: places)..start();
    final photos = LibraryRepository(db: database, index: index, updater: updater, recycleBin: bin, places: places);
    await photos.finishInterrupted();
    void useLibraryOptions() => photos.options = settings.library;
    settings.addListener(useLibraryOptions);
    useLibraryOptions();
    final notice = AndroidTaskNotice();
    final stars = PhotoStars(photos);
    unawaited(stars.load());
    return AppServices(
      stars: stars,
      tasks: TaskQueue(notice),
      notice: notice,
      tagList: TagList(photos: photos, store: store, file: DiskTextFile(p.join(folder, 'tags.txt'))),
      words: WordList(photos),
      histories: InputHistories(store),
      places: places,
      addresses: AddressLookup(
        photos: photos,
        service: const AndroidAddressService(),
        settings: settings,
        places: places,
      ),
      location: const AndroidLocationService(),
      map: const OpenFreeMapSurface(),
      mapMemory: MapMemoryStore(store),
      pinned: PinnedMode(const AndroidPinningService()),
      photos: photos,
      settings: store,
      appSettings: settings,
      actions: const AndroidPhotoActions(),
      openVideo: openSystemVideo,
      access: access,
      updateLibrary: updater.update,
      accentColor: accent,
      wasRebuilt: wasRebuilt,
    );
  }
}

/// Follows the language of the phone (AUT-21).
class _LocaleObserver with WidgetsBindingObserver {
  _LocaleObserver(this._onChanged);

  final VoidCallback _onChanged;

  @override
  void didChangeLocales(List<Locale>? locales) => _onChanged();
}
