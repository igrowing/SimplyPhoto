import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/about/about_parts.dart';
import 'package:simplyphoto/features/about/about_screen.dart';
import 'package:simplyphoto/features/about/license_list.dart';
import 'package:simplyphoto/features/about/privacy_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/l10n/app_localizations_en.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

import '../../fakes.dart';

void main() {
  late List<Uri> opened;
  final texts = AppLocalizationsEn();

  Future<void> show(WidgetTester tester, {FakePhotos? photos, bool isPinned = false, bool hasBrowser = true}) async {
    opened = [];
    final pinning = FakePinning();
    final pinned = PinnedMode(pinning);
    addTearDown(pinned.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => PinnedScope(mode: pinned, child: child ?? const SizedBox.shrink()),
        home: AboutScreen(
          photos: photos ?? (FakePhotos(5)..filtered = [1, 2, 3, 4, 5]),
          loadVersion: () async => '1.2.3 (4)',
          openPage: (page) async {
            opened.add(page);
            return hasBrowser;
          },
        ),
      ),
    );
    if (isPinned) pinning.pin(isPinned: true);
    await tester.pumpAndSettle();
  }

  Future<void> tapLink(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('ABO-1, ABO-2 the parts are there in their order, and a test build is recognizable', (tester) async {
    await show(tester);
    expect(find.textContaining('About SimplyPhoto by SimplyTools (test version)'), findsOneWidget);
    expect(find.text('Version 1.2.3 (4)'), findsOneWidget);
    expect(
      [for (final heading in tester.widgetList<AboutHeading>(find.byType(AboutHeading))) heading.text],
      ['Find', 'View', 'Organize', 'Privacy', 'Permissions', 'License', 'Made with', 'Translators', 'Your library'],
    );
    expect(find.text('4 photos\n1 video\n5 photos and videos'), findsOneWidget);
  });

  testWidgets('ABO-2 the error is shown if the library cannot be read', (tester) async {
    await show(tester, photos: _Broken());
    expect(find.textContaining('The library cannot be read: '), findsOneWidget);
  });

  testWidgets('ABO-3 what the app is made with is named with author and license', (tester) async {
    await show(tester);
    for (final credit in [
      'OpenStreetMap contributors (ODbL)',
      'OpenMapTiles (CC BY 4.0)',
      'OpenFreeMap (MIT)',
      'MapLibre contributors (BSD 2-Clause)',
      'GeoNames (CC BY 4.0)',
      'Microsoft (MIT)',
      'LiteRT, which runs it: Google (Apache 2.0)',
      'Google (CC BY 4.0)',
    ]) {
      expect(find.textContaining(credit), findsOneWidget, reason: credit);
    }
  });

  test('ABO-3 the licenses of what is no Dart package are listed too, also if a package cannot read its own', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    LicenseRegistry.addLicense(() => Stream.error(const FormatException('A notice has no license text.')));
    LicenseRegistry.addLicense(() => Stream.value(const LicenseEntryWithLineBreaks(['later'], 'MIT')));
    final licenses = await readLicenses(rootBundle);
    expect(
      licenses.keys,
      containsAll(['MapLibre Native', 'TinyCLIP', 'LiteRT', 'Media3', 'AndroidX', 'Rust standard library', 'later']),
    );
    for (final MapEntry(key: name, value: entries) in licenses.entries) {
      expect(entries.expand((entry) => entry.paragraphs), isNotEmpty, reason: name);
    }
  });

  test('ABO-3 notices are read with both kinds of line ends', () {
    final text = 'a\nb\n\nOne\n\nTwo\n${'-' * 80}\nc\n\nThree\n';
    for (final notices in [parseNotices(text), parseNotices(text.replaceAll('\n', '\r\n'))]) {
      expect([for (final entry in notices) entry.packages.join(' ')], ['a b', 'c']);
      expect(notices.first.paragraphs.map((paragraph) => paragraph.text), ['One', 'Two']);
    }
  });

  testWidgets('ABO-3 the text of a license can be read', (tester) async {
    await show(tester);
    await tester.runAsync(() async {
      await tester.ensureVisible(find.text('All libraries and their licenses'));
      await tester.pump();
      await tester.tap(find.text('All libraries and their licenses'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('AndroidX'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Apache License'), findsWidgets);
  });

  testWidgets('ABO-4 a link opens in the browser, or a message says that there is none', (tester) async {
    await show(tester, hasBrowser: false);
    await tapLink(tester, 'Source code on GitHub');
    expect(opened, [Uri.parse('https://github.com/igrowing/SimplyPhoto')]);
    expect(find.text('No app on this phone can open this.'), findsOneWidget);
  });

  testWidgets('ABO-5 while pinned links do not lead out of the app', (tester) async {
    await show(tester, isPinned: true);
    await tapLink(tester, 'Source code on GitHub');
    expect(opened, isEmpty);
    await tapLink(tester, 'Privacy statement');
    expect(find.byType(PrivacyScreen), findsOneWidget);
    await tapLink(tester, 'Privacy policy of OpenFreeMap');
    expect(opened, isEmpty);
  });

  testWidgets('ABO-1 OK closes the page', (tester) async {
    await show(tester);
    await tapLink(tester, 'Privacy statement');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyScreen), findsNothing);
    expect(find.byType(AboutScreen), findsOneWidget);
  });

  testWidgets('NFR-8 the page is whole on a small screen with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 480)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester);
    await tapLink(tester, 'Privacy statement');
    expect(tester.takeException(), isNull);
  });

  test('ABO-6, ABO-7 the statement on GitHub says the same as the one in the app', () {
    final statement = [
      '# SimplyPhoto: privacy statement',
      for (final (:title, :text, :link) in privacyParts(texts)) ...[
        '## $title',
        text,
        if (link case (final name, final page)) '[$name]($page)',
      ],
    ].join('\n\n');
    expect(File('PRIVACY.md').readAsStringSync().replaceAll('\r\n', '\n').trim(), statement);
  });
}

class _Broken extends FakePhotos {
  _Broken() : super(1);

  @override
  Future<PhotoList> photos(PhotoSource source, SortOrder order) async => throw const FormatException('damaged');
}
