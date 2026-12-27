import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/library_services.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/address_service.dart';
import 'package:simplyphoto/platform/device_service.dart';
import 'package:simplyphoto/platform/location_service.dart';
import 'package:simplyphoto/platform/map_surface.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/photo_actions.dart';
import 'package:simplyphoto/platform/pinning_service.dart';
import 'package:simplyphoto/platform/request_service.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/platform/text_file.dart';
import 'package:simplyphoto/platform/video_playback.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/auto_tagger.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/map_memory_store.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/problem_reports.dart';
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
    required this.tagger,
    required this.device,
    required this.problems,
    required this.requests,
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

  /// Recognizes what is in the photos.
  final AutoTagger tagger;

  /// Battery and temperature.
  final DeviceService device;

  /// Reports of crashes.
  final ProblemReports problems;

  /// What other apps ask for.
  final RequestService requests;

  /// Colour of the system, `null` if it has none (LOK-1).
  final int? accentColor;

  /// Whether a damaged library was just replaced (LIB-18).
  final bool wasRebuilt;

  /// Opens the library and creates the services for Android.
  ///
  /// The app itself [isApp]. A screen that only chooses photos for another app may run beside it and with the same
  /// library, which it leaves to the app.
  static Future<AppServices> open({required bool isApp}) async {
    final requests = AndroidRequestService();
    final notice = isApp ? AndroidTaskNotice() : const NoTaskNotice();
    final tasks = TaskQueue(notice);
    final (accent, library) = await (
      systemAccentColor(),
      LibraryServices.open(
        notice: isApp ? notice : null,
        isBusy: () => tasks.isRunning,
        updateElsewhere: isApp ? null : requests.updateApp,
      ),
    ).wait;
    final LibraryServices(:store, :settings, :places, :photos, :tagger, :problems) = library;
    if (isApp) requests.answerUpdates(library.updater.update);
    final stars = PhotoStars(photos);
    unawaited(stars.load());
    return AppServices(
      stars: stars,
      tasks: tasks,
      notice: notice,
      tagger: tagger,
      problems: problems,
      requests: requests,
      device: const AndroidDeviceService(),
      tagList: TagList(photos: photos, store: store, file: DiskTextFile(p.join(library.folder, 'tags.txt'))),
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
      access: const AndroidAccessService(),
      updateLibrary: library.updater.update,
      accentColor: accent,
      wasRebuilt: library.wasRebuilt,
    );
  }
}
