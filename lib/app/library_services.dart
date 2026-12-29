import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/data/library_database.dart';
import 'package:simplyphoto/data/library_repository.dart';
import 'package:simplyphoto/data/library_updater.dart';
import 'package:simplyphoto/data/place_service.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/access_service.dart';
import 'package:simplyphoto/platform/background_work.dart';
import 'package:simplyphoto/platform/device_service.dart';
import 'package:simplyphoto/platform/media_index.dart';
import 'package:simplyphoto/platform/photo_recognizer.dart';
import 'package:simplyphoto/platform/problem_source.dart';
import 'package:simplyphoto/platform/recycle_bin.dart';
import 'package:simplyphoto/platform/task_notice.dart';
import 'package:simplyphoto/platform/video_playback.dart';
import 'package:simplyphoto/shared/app_language.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/auto_tagger.dart';
import 'package:simplyphoto/shared/label_names.dart';
import 'package:simplyphoto/shared/problem_reports.dart';

/// The services around the library. They work without a screen too, for the check in the background (AUT-13).
class LibraryServices {
  LibraryServices._({
    required this.folder,
    required this.store,
    required this.settings,
    required this.places,
    required this.updater,
    required this.photos,
    required this.tagger,
    required this.problems,
    required this.wasRebuilt,
  });

  static final _log = Logger('LibraryServices');

  /// Where the app keeps its own files.
  final String folder;

  /// Remembered values.
  final SettingsStore store;

  /// The values of the settings screen.
  final AppSettings settings;

  /// The place list.
  final PlaceService places;

  /// Follows the system media index.
  final LibraryUpdater updater;

  /// All photos.
  final LibraryRepository photos;

  /// Recognizes what is in the photos.
  final AutoTagger tagger;

  /// Reports of crashes.
  final ProblemReports problems;

  /// Whether a damaged library was just replaced (LIB-18).
  final bool wasRebuilt;

  /// Opens the library for Android.
  ///
  /// [notice] shows long work, and [isBusy] says whether a task of the user runs. Neither exists without a screen.
  /// With [updateElsewhere] another part of the app may keep the library up to date instead; it returns whether it did.
  static Future<LibraryServices> open({
    TaskNotice? notice,
    bool Function()? isBusy,
    Future<bool> Function()? updateElsewhere,
  }) async {
    // First, so that it also notices what goes wrong from here on (STA-6).
    final problems = ProblemReports(AndroidProblemSource())..watch();
    try {
      return await _open(problems, notice: notice, isBusy: isBusy, updateElsewhere: updateElsewhere);
    }
    // Whatever it is, the app cannot start with it. The main screen says so.
    // ignore: avoid_catches_without_on_clauses
    catch (e, s) {
      await problems.record(e, s);
      rethrow;
    }
  }

  static Future<LibraryServices> _open(
    ProblemReports problems, {
    required TaskNotice? notice,
    required bool Function()? isBusy,
    required Future<bool> Function()? updateElsewhere,
  }) async {
    final index = AndroidMediaIndex();
    const access = AndroidAccessService();
    const background = AndroidBackgroundWork();
    var wasRebuilt = false;
    final (folder, hasBin, words) = await (
      libraryFolder(),
      index.hasRecycleBin(),
      rootBundle.load('assets/labels.bin'),
    ).wait;
    final vocabulary = LabelVocabulary.decode(Uint8List.sublistView(words));
    final bin = hasBin ? SystemRecycleBin(index) : const OwnRecycleBin();
    final database = await openLibraryDatabase(p.join(folder, 'library.db'), onRebuilt: () => wasRebuilt = true);
    final store = DatabaseSettingsStore(database);
    final settings = await AppSettings.load(store);
    // The same as on the screen, so that places and recognized words are in the language of the app (AUT-5, AUT-21).
    Locale language() => appLocale(switch (settings.language) {
      final chosen? => [chosen],
      null => [for (final locale in PlatformDispatcher.instance.locales) locale.toLanguageTag()],
    });
    final places = PlaceService(language: language().toLanguageTag());
    final updater = LibraryUpdater(
      db: database,
      index: index,
      access: access,
      bin: bin,
      places: places,
      updateElsewhere: updateElsewhere,
      playsAvi: playsAvi,
    )..start();
    final photos = LibraryRepository(db: database, index: index, updater: updater, recycleBin: bin, places: places);
    String? labelLanguage;
    void useLanguage() {
      final locale = language();
      places.language = locale.toLanguageTag();
      final texts = lookupAppLocalizations(locale);
      if (texts.localeName == labelLanguage) return;
      labelLanguage = texts.localeName;
      photos.labelTexts = labelTexts(vocabulary, own: texts, english: lookupAppLocalizations(englishLocale));
    }

    void useLibraryOptions() {
      photos
        ..options = settings.library
        ..people.isShown = settings.groupsFaces;
    }

    settings
      ..addListener(useLanguage)
      ..addListener(useLibraryOptions);
    WidgetsBinding.instance.addObserver(_LocaleObserver(useLanguage));
    useLanguage();
    useLibraryOptions();
    final tagger = AutoTagger(
      photos: photos,
      vocabulary: vocabulary,
      recognizer: const AndroidPhotoRecognizer(),
      device: const AndroidDeviceService(),
      background: background,
      settings: settings,
      store: store,
      isBusy: isBusy ?? () => false,
      notice: notice == null
          ? null
          : TaggingNotice(
              notice,
              text: () {
                final texts = lookupAppLocalizations(language());
                return TaskNoticeText(channel: texts.taskChannel, title: texts.recognizingPhotos, cancel: texts.cancel);
              },
              progressOf: (done, total) => lookupAppLocalizations(language()).photosScanned(done, total),
            ),
    );
    final services = LibraryServices._(
      folder: folder,
      store: store,
      settings: settings,
      places: places,
      updater: updater,
      photos: photos,
      tagger: tagger,
      problems: problems,
      wasRebuilt: wasRebuilt,
    );
    // An interrupted copy is finished by the app itself, which may be starting now.
    final hasScreen = notice != null;
    if (hasScreen) await photos.finishInterrupted();
    await background.listen(
      onCheck: services._check,
      // With a screen the work goes on when the system wants the job to end.
      onStop: hasScreen ? () {} : tagger.stop,
    );
    return services;
  }

  /// Looks for new photos while the app is closed (AUT-13). Returns whether some are left to be recognized.
  Future<bool> _check() async {
    await updater.update();
    try {
      await photos.cleanRecycleBin();
    } on Exception catch (e, s) {
      _log.severe('The recycle bin could not be cleaned', e, s);
    }
    return tagger.checkInBackground();
  }
}

/// Follows the language of the phone (AUT-21).
class _LocaleObserver with WidgetsBindingObserver {
  _LocaleObserver(this._onChanged);

  final VoidCallback _onChanged;

  @override
  void didChangeLocales(List<Locale>? locales) => _onChanged();
}
