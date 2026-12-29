import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/settings/settings_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_language.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/auto_tagger.dart';
import 'package:simplyphoto/shared/face_image.dart';
import 'package:simplyphoto/shared/problem_reports.dart';

import '../../fakes.dart';

void main() {
  late MemorySettings store;
  late AppSettings settings;
  late FakePhotos photos;
  late FakeDevice device;
  late AutoTagger tagger;
  late FakeProblemSource source;
  late ProblemReports problems;
  late FakeActions actions;

  setUp(() async {
    store = MemorySettings();
    settings = await AppSettings.load(store);
    photos = FakePhotos(3);
    device = FakeDevice();
    source = FakeProblemSource();
    problems = ProblemReports(source);
    actions = FakeActions();
    tagger = fakeTagger(photos, settings, store, device: device);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 1000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScreen(
          settings: settings,
          photos: photos,
          tagger: tagger,
          onBatterySettings: device.openBatterySettings,
          problems: problems,
          onShareText: actions.shareText,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('22 the defaults are those of the requirements', () {
    expect((settings.theme, settings.language), (AppTheme.system, null));
    expect(settings.slideshowInterval, const Duration(milliseconds: 1500));
    expect(settings.toolbarDelay, const Duration(seconds: 3));
    expect((settings.photoGap, settings.library.showVideos), (5, true));
    expect(settings.pansAndZooms, isFalse);
    expect((settings.recognizesPhotos, settings.groupsFaces, settings.recognizesOnlyCharging), (true, true, false));
  });

  test('22 all values are remembered', () async {
    await settings.setTheme(AppTheme.dark);
    await settings.setLanguage('en');
    await settings.setSlideshowInterval(const Duration(seconds: 4));
    await settings.setPansAndZooms(value: true);
    await settings.setToolbarDelay(null);
    await settings.setPhotoGap(0);
    await settings.setLibrary(const LibraryOptions(showVideos: false));
    await settings.setRecognizesPhotos(value: false);
    await settings.setRecognizesOnlyCharging(value: true);
    final again = await AppSettings.load(store);
    expect((again.recognizesPhotos, again.recognizesOnlyCharging), (false, true));
    expect((again.theme, again.language, again.photoGap), (AppTheme.dark, 'en', 0));
    expect((again.slideshowInterval, again.toolbarDelay), (const Duration(seconds: 4), null));
    expect((again.library.showVideos, again.pansAndZooms), (false, true));
  });

  test('SET-4 invalid numbers are refused, and damaged values are not used', () async {
    expect(() => settings.setPhotoGap(-1), throwsFormatException);
    expect(() => settings.setSlideshowInterval(Duration.zero), throwsFormatException);
    expect(() => settings.setToolbarDelay(const Duration(hours: 1)), throwsFormatException);
    expect(settings.photoGap, 5);
    expect(store.values, isEmpty);
    store.values.addAll({'settings.photoGap': 'wide', 'settings.theme': 'pink', 'settings.library': '{'});
    final again = await AppSettings.load(store);
    expect((again.photoGap, again.theme, again.library), (5, AppTheme.system, const LibraryOptions()));
  });

  testWidgets('NFR-15 every language is offered by its own name, and the choice is kept', (tester) async {
    await open(tester);
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    for (final tag in offeredLanguages) {
      await tester.scrollUntilVisible(find.text(languageName(tag)), 100, scrollable: find.byType(Scrollable).last);
    }
    await tester.tap(find.text('繁體中文'));
    await tester.pumpAndSettle();
    expect(settings.language, 'zh-Hant');
    expect(find.text('繁體中文'), findsOneWidget);
  });

  testWidgets('SET-2 the group shows how far the recognition is, and its switches work', (tester) async {
    photos.unlabelled = [2];
    device.now = const DeviceState(battery: 80, isCharging: false, isWarm: true, isBackgroundRestricted: false);
    await open(tester);
    await tester.runAsync(() async {
      await tagger.show();
      await pumpEventQueue();
    });
    await tester.scrollUntilVisible(find.text('Look up addresses'), 200);
    await tester.pumpAndSettle();
    expect(find.text('2 of 3 photos analyzed'), findsOneWidget);
    expect(find.text('Waits until the phone is cooler'), findsOneWidget);
    await tester.tap(find.text('Only when charging'));
    await tester.pumpAndSettle();
    expect(settings.recognizesOnlyCharging, isTrue);
    await tester.ensureVisible(find.text('Recognize photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recognize photos'));
    await tester.pumpAndSettle();
    expect(settings.recognizesPhotos, isFalse);
    // Faces are still looked for (PEO-1).
    expect(find.textContaining('photos analyzed'), findsOneWidget);
    await tester.tap(find.text('Group people by faces'));
    await tester.pumpAndSettle();
    expect(settings.groupsFaces, isFalse);
    // Nothing is said about work that is not done.
    expect(find.textContaining('photos analyzed'), findsNothing);
    tagger.dispose();
  });

  testWidgets('PEO-15 face data is deleted only after a question', (tester) async {
    photos.people.persons = [fakePerson(1)];
    await open(tester);
    await tester.scrollUntilVisible(find.text('Look up addresses'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete face data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(photos.people.calls, isEmpty);
    await tester.tap(find.text('Delete face data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(photos.people.calls, ['deleteAll']);
    // Nothing is left to delete.
    await tester.tap(find.text('Delete face data'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel'), findsNothing);
    tagger.dispose();
  });

  testWidgets('AUT-18 a tap on the state opens the settings of the battery', (tester) async {
    photos
      ..ids = [for (var i = 0; i < 99; i++) i]
      ..unlabelled = [for (var i = 0; i < 99; i++) i];
    final never = Completer<void>();
    final recognizer = FakeRecognizer()..before = (_) => never.future;
    final busy = fakeTagger(photos, settings, store, device: device, recognizer: recognizer);
    device.now = const DeviceState(battery: 80, isCharging: false, isWarm: false, isBackgroundRestricted: true);
    tagger = busy;
    await open(tester);
    await tester.runAsync(() async {
      await busy.show();
      await pumpEventQueue();
    });
    await tester.scrollUntilVisible(find.text('Look up addresses'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Tap to change that'));
    expect(device.opened, 1);
    busy.dispose();
  });

  testWidgets('STA-8 there is no entry for reports while there are none', (tester) async {
    await problems.load();
    await open(tester);
    await tester.scrollUntilVisible(find.text('Rebuild media database'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Problem reports'), findsNothing);
  });

  testWidgets('STA-8 reports are listed, and each can be viewed, shared and deleted', (tester) async {
    await problems.record(StateError('Anna.jpg'), StackTrace.fromString('#0 main'));
    await open(tester);
    await tester.scrollUntilVisible(find.text('Problem reports'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Problem reports'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('An error the app survived'));
    await tester.pumpAndSettle();
    final shown = tester.widget<SelectableText>(find.byType(SelectableText)).data;
    expect(shown, allOf(contains('StateError\n#0 main'), isNot(contains('Anna'))));
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(actions.sharedText, shown);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this report?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(source.files, hasLength(greaterThan(1)));
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('No reports'), findsOneWidget);
    expect(source.files.keys, ['state.json']);
  });

  testWidgets('SET-1 times are chosen in seconds with a slider', (tester) async {
    await open(tester);
    expect(find.text('1.5 s'), findsOneWidget);
    expect(find.text('3 s'), findsOneWidget);
    expect(find.textContaining('1500'), findsNothing);
    await tester.drag(find.byType(Slider).at(1), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(find.text('Never'), findsOneWidget);
    expect(settings.toolbarDelay, isNull);
  });

  testWidgets('VIE-36 the movement of a slideshow is switched on below its interval', (tester) async {
    await open(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Pan and zoom'), greaterThan(top('Slideshow interval')));
    expect(top('Pan and zoom'), lessThan(top('Hide toolbar after')));
    await tester.tap(find.text('Pan and zoom'));
    await tester.pumpAndSettle();
    expect(settings.pansAndZooms, isTrue);
  });

  testWidgets('22 theme and videos are changed at once', (tester) async {
    await open(tester);
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(settings.theme, AppTheme.dark);
    await tester.tap(find.text('Show videos'));
    await tester.pumpAndSettle();
    expect(settings.library.showVideos, isFalse);
  });

  testWidgets('CAM-4 shows the folders found and lets the user add and remove some', (tester) async {
    await open(tester);
    await tester.tap(find.text('Camera folders'));
    await tester.pumpAndSettle();
    final camera = tester.getTopLeft(find.text('DCIM/Camera')).dy;
    expect(camera, lessThan(tester.getTopLeft(find.text('Pictures')).dy));
    expect(find.text('9 photos and videos'), findsOneWidget);
    expect(find.text('1 photo or video\nFound automatically'), findsOneWidget);
    await tester.tap(find.text('Pictures'));
    await tester.tap(find.text('DCIM/Camera'));
    await tester.pumpAndSettle();
    final folders = await photos.folders();
    expect(folders.map(settings.library.isInCameraTab), [true, false]);
  });

  testWidgets('SET-3 a rebuild warns first, and tells its start and end', (tester) async {
    await open(tester);
    await tester.scrollUntilVisible(find.text('Rebuild media database'), 100);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rebuild media database'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(photos.rebuilds, 0);
    await tester.tap(find.text('Rebuild media database'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rebuild'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(photos.rebuilds, 1);
    expect(find.text('Reading all photos again …'), findsOneWidget);
    photos.rebuilt.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('All photos were read again in'), findsOneWidget);
  });

  testWidgets('COL-13, COL-23 hidden albums are listed with path and number, and can be shown again', (tester) async {
    await open(tester);
    expect(find.text('Hidden albums'), findsNothing);
    const pets = PhotoFolder(volume: 'primary', path: 'Pictures/Pets', count: 5);
    const birds = PhotoFolder(volume: 'primary', path: 'Pictures/Birds', count: 4);
    photos.hidden = const [
      pets,
      PhotoFolder(volume: 'primary', path: 'WhatsApp/Media/WhatsApp Images', count: 2),
      PhotoFolder(volume: 'primary', path: 'WhatsApp/Media/WhatsApp Video', count: 1),
    ];
    await settings.setLibrary(
      const LibraryOptions()
          .withHidden(const FolderAlbumId(pets), isHidden: true)
          .withHidden(const MessengerAlbumId(Messenger.whatsApp), isHidden: true),
    );
    await settings.setAlbums(const AlbumChoices().withHiddenFromAll(birds, isHidden: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hidden albums'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pictures/Pets'), findsOneWidget);
    expect(find.textContaining('5 '), findsOneWidget);
    expect(find.textContaining('3 '), findsOneWidget);
    expect(find.textContaining('Hidden from all apps'), findsOneWidget);
    Future<void> showAgain(String name) async {
      final row = find.ancestor(of: find.text(name), matching: find.byType(ListTile));
      await tester.tap(find.descendant(of: row, matching: find.text('Show again')));
      await tester.pumpAndSettle();
    }

    photos.refusal = const FolderException(FolderProblem.failed);
    await showAgain('Birds');
    expect(find.text('The folder could not be changed.'), findsOneWidget);
    expect(settings.albums.hiddenFromAll, hasLength(1));
    photos.refusal = null;
    await showAgain('Birds');
    expect(photos.commands, ['show Pictures/Birds']);
    expect(settings.albums.hiddenFromAll, isEmpty);
    await showAgain('Pets');
    await showAgain('WhatsApp');
    expect(settings.library.hidesAlbums, isFalse);
    expect(find.text('No album is hidden.'), findsOneWidget);
  });

  testWidgets('PEO-23 the hidden album of a person is listed with the face, and can be shown again', (tester) async {
    photos.people.persons = [fakePerson(1, name: 'Ann'), fakePerson(2, count: 7, isHidden: true)];
    await open(tester);
    await tester.tap(find.text('Hidden albums'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Their photos still appear'), findsOneWidget);
    expect(find.textContaining('do not appear'), findsNothing);
    expect(find.text('Ann'), findsNothing);
    expect(find.widgetWithText(ListTile, 'Unnamed person'), findsOneWidget);
    expect(find.byType(FaceView), findsOneWidget);
    photos.people.hasFailed = true;
    await tester.tap(find.text('Show again'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Unnamed person'), findsOneWidget);
    photos.people.hasFailed = false;
    await tester.tap(find.text('Show again'));
    await tester.pumpAndSettle();
    expect(photos.people.calls, [('show', '2')]);
    expect(find.text('No album is hidden.'), findsOneWidget);
  });

  testWidgets('AUT-22, AUT-24 addresses can be switched on and off, and deleted', (tester) async {
    photos.addresses[1] = 'Via Roma 12';
    await open(tester);
    final button = find.text('Delete known addresses');
    await tester.scrollUntilVisible(button, 100);
    await tester.pumpAndSettle();
    expect(settings.looksUpAddresses, isTrue);
    for (final isOn in [false, true, false]) {
      await tester.tap(find.text('Look up addresses'));
      await tester.pumpAndSettle();
      expect(settings.looksUpAddresses, isOn);
    }
    // Switching off keeps them.
    expect(photos.addresses, isNotEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Delete the known addresses?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(photos.addresses, isNotEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(photos.addresses, isEmpty);
  });
}
