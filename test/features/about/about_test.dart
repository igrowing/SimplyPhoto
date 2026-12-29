import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/about/about_parts.dart';
import 'package:simplyphoto/features/about/about_screen.dart';
import 'package:simplyphoto/features/about/privacy_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/l10n/app_localizations_en.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

import '../../fakes.dart';

void main() {
  testWidgets('NFR-16 the icons of the tips stand beside their words in right-to-left languages', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Align(alignment: Alignment.topRight, child: TextWithIcons('⋮ אבג > 🔽 דהו ⬅️')),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(find.byType(RichText).first);
    final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
    double leftOf(IconData icon) {
      // As a widget it would be placed in the wrong order.
      final at = text.indexOf(String.fromCharCode(icon.codePoint));
      expect(at, isNonNegative);
      return paragraph.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).first.left;
    }

    expect(leftOf(Icons.more_vert), greaterThan(leftOf(Icons.filter_alt_outlined)));
    // Back points the other way there.
    expect(leftOf(Icons.filter_alt_outlined), greaterThan(leftOf(Icons.arrow_forward)));
  });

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
          loadVersion: () async => '1.2.3',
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
    expect(find.text('Version 1.2.3'), findsOneWidget);
    expect(
      [for (final heading in tester.widgetList<AboutHeading>(find.byType(AboutHeading))) heading.text],
      ['How to', 'Find', 'View', 'Organize', 'Privacy', 'Permissions', 'License', 'Made with', 'Your library'],
    );
    expect(find.text('4 photos\n1 video\n5 photos and videos'), findsOneWidget);
  });

  testWidgets('ABO-2 the tips show the icons of the buttons, and tell how to make a backup', (tester) async {
    await show(tester);
    final tips = [for (final tip in tester.widgetList<TextWithIcons>(find.byType(TextWithIcons))) tip.text].join();
    for (final MapEntry(key: emoji, value: icon) in TextWithIcons.icons.entries) {
      expect(tips, contains(emoji));
      expect(find.byIcon(icon), findsWidgets, reason: emoji);
    }
    // No emoji is left that Android 10 may not know.
    final shown = find.textContaining(RegExp('[^\\x00-\\u2fff\\ufffc👆👇]', unicode: true));
    expect(find.descendant(of: find.byType(TextWithIcons), matching: shown), findsNothing);
    expect(find.text('Backup'), findsOneWidget);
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
      'Shiqi Yu (MIT)',
      'Yaoyao Zhong, Weihong Deng (Apache 2.0)',
      'Google (CC BY 4.0)',
      'Dominic Szablewski (MIT)',
    ]) {
      expect(find.textContaining(credit), findsOneWidget, reason: credit);
    }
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
