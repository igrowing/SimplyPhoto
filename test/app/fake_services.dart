import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/shared/address_lookup.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/input_histories.dart';
import 'package:simplyphoto/shared/map_memory_store.dart';
import 'package:simplyphoto/shared/photo_stars.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/problem_reports.dart';
import 'package:simplyphoto/shared/tag_list.dart';
import 'package:simplyphoto/shared/task_queue.dart';
import 'package:simplyphoto/shared/word_list.dart';

import '../fakes.dart';

/// The services of the app without a phone.
Future<AppServices> fakeServices(
  FakePhotos photos, {
  FakeAccess? access,
  FakeActions? actions,
  FakeMap? map,
  MemorySettings? memory,
  FakePinning? pinning,
  FakeProblemSource? problems,
  FakeRequests? requests,
}) async {
  final store = memory ?? MemorySettings();
  final settings = await AppSettings.load(store);
  final places = FakePlaces();
  final notice = FakeNotice();
  return AppServices(
    photos: photos,
    settings: store,
    access: access ?? FakeAccess(fullAccess),
    updateLibrary: () async {},
    appSettings: settings,
    actions: actions ?? FakeActions(),
    openVideo: (_, {clip}) async => FakeVideo(),
    stars: PhotoStars(photos),
    tasks: TaskQueue(notice),
    notice: notice,
    tagList: TagList(photos: photos, store: store, file: MemoryFile()),
    words: WordList(photos),
    histories: InputHistories(store),
    places: places,
    addresses: AddressLookup(photos: photos, service: FakeAddresses(), settings: settings, places: places),
    location: FakeLocation(),
    map: map ?? FakeMap(),
    mapMemory: MapMemoryStore(store),
    pinned: PinnedMode(pinning ?? FakePinning()),
    tagger: fakeTagger(photos, settings, store),
    device: FakeDevice(),
    problems: ProblemReports(problems ?? FakeProblemSource()),
    requests: requests ?? FakeRequests(),
  );
}

/// The tab called [name], with or without a number behind it (TAB-9).
Finder tabNamed(String name) =>
    find.descendant(of: find.byType(TabBar), matching: find.textContaining(RegExp('^$name( |\$)')));
