import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_language.dart';

/// The languages of NFR-15.
const _languages = {
  'ar',
  'cs',
  'de',
  'en',
  'es',
  'fr',
  'he',
  'hi',
  'it',
  'ja',
  'nl',
  'pl',
  'pt',
  'ru',
  'tr',
  'uk',
  'zh',
  'zh-Hant',
};

/// Languages whose plural form for 1 is also used for 21, 31 and so on.
const _oneIsAlso21 = {'ru', 'uk'};

/// The texts of a language, without their descriptions.
Map<String, String> _texts(String tag) {
  final file = File('lib/l10n/app_${tag.replaceAll('-', '_')}.arb').readAsStringSync();
  return {
    for (final MapEntry(:key, :value) in (jsonDecode(file) as Map<String, Object?>).entries)
      if (!key.startsWith('@') && value is String) key: value,
  };
}

/// The names in braces. What follows the name of a case, such as `=0{empty}`, is a text.
Set<String> _placeholders(String text) => {
  for (final match in RegExp(r'(?<!\w)\{(\w+)(?=\}|, (?:plural|select),)').allMatches(text)) ?match[1],
};

void main() {
  final english = _texts('en');

  test('NFR-15 the settings offer exactly the languages with texts', () {
    expect({for (final locale in AppLocalizations.supportedLocales) locale.toLanguageTag()}, _languages);
    expect(offeredLanguages.toSet(), _languages);
    expect({for (final tag in _languages) languageName(tag)}, hasLength(_languages.length));
    expect(AppLocalizations.supportedLocales.first, englishLocale);
  });

  for (final tag in _languages) {
    test('NFR-15, NFR-17 every text exists in $tag, with its placeholders', () {
      final texts = _texts(tag);
      expect(texts.keys.toSet(), english.keys.toSet());
      for (final MapEntry(:key, :value) in texts.entries) {
        expect(value.trim(), isNotEmpty, reason: key);
        if (key == 'labelName') continue;
        final expected = _placeholders(english[key] ?? '');
        // The name of the album cannot be told: the form for 1 is also that for 21.
        if (key == 'albumsHidden' && _oneIsAlso21.contains(tag)) expected.remove('album');
        expect(_placeholders(value), expected, reason: key);
      }
    });

    test('AUT-5 every word to recognize has a text in $tag', () {
      final vocabulary = LabelVocabulary.decode(File('assets/labels.bin').readAsBytesSync());
      final texts = lookupAppLocalizations(appLocale([tag]));
      for (final name in vocabulary.allNames) {
        final text = texts.labelName(name);
        expect(text.trim(), isNotEmpty, reason: name);
        // Technical names in camel case never appear.
        if (name.contains(RegExp('[A-Z]'))) expect(text, isNot(name));
      }
    });

    test('NFR-17 counted texts name the one album or the number in $tag', () {
      final texts = lookupAppLocalizations(appLocale([tag]));
      expect(texts.albumsHidden(1, 'Rome'), contains(_oneIsAlso21.contains(tag) ? '1' : 'Rome'));
      // Not 2, which Arabic writes without a number.
      for (final count in [3, 5, 11, 21, 100]) {
        expect(texts.albumsHidden(count, 'Rome'), allOf(contains('$count'), isNot(contains('Rome'))));
        expect(texts.photosCopied(count, 'Rome'), allOf(contains('$count'), contains('Rome')));
      }
    });

    testWidgets('NFR-15 numbers and dates can be written in $tag', (tester) async {
      late BuildContext inside;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: appLocale([tag]),
          home: Builder(
            builder: (context) {
              inside = context;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final language = Localizations.localeOf(inside).toLanguageTag();
      expect(language, tag);
      expect(NumberFormat.decimalPattern(language).format(1234), isNotEmpty);
      expect(DateFormat.MMMM(language).format(DateTime(2024, 5)), isNotEmpty);
      expect(
        Directionality.of(inside),
        const {'ar', 'he'}.contains(tag) ? TextDirection.rtl : TextDirection.ltr,
        reason: 'NFR-16',
      );
    });
  }

  test('NFR-15 the best language of the phone is used, English if there is none', () {
    const expected = {
      'de-AT': 'de',
      'pt-PT': 'pt',
      'iw-IL': 'he',
      'zh-CN': 'zh',
      'zh-Hans-SG': 'zh',
      'zh-TW': 'zh-Hant',
      'zh-Hant-HK': 'zh-Hant',
      'fi-FI': 'en',
    };
    for (final MapEntry(key: tag, value: language) in expected.entries) {
      expect(appLocale([tag]).toLanguageTag(), language, reason: tag);
    }
    expect(appLocale(['fi-FI', 'uk-UA', 'de-DE']), const Locale('uk'));
    expect(appLocale(const []), englishLocale);
  });

  test('NFR-15 the entry in the list of editors is translated too', () {
    for (final tag in _languages.difference({'en'})) {
      final folder = const {'he': 'iw', 'zh-Hant': 'b+zh+Hant'}[tag] ?? tag;
      final file = File('android/app/src/main/res/values-$folder/strings.xml');
      expect(file.readAsStringSync(), contains('name="edit_properties"'), reason: tag);
    }
  });
}
