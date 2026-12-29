import 'dart:ui';

import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The language that stands in for all others (NFR-17).
const englishLocale = Locale('en');

/// Languages by their own name, in the order of the settings (NFR-15).
const _languageNames = {
  'cs': 'Čeština',
  'de': 'Deutsch',
  'en': 'English',
  'es': 'Español',
  'fr': 'Français',
  'it': 'Italiano',
  'nl': 'Nederlands',
  'pl': 'Polski',
  'pt': 'Português (Brasil)',
  'tr': 'Türkçe',
  'ru': 'Русский',
  'uk': 'Українська',
  'he': 'עברית',
  'ar': 'العربية',
  'hi': 'हिन्दी',
  'ja': '日本語',
  'zh': '简体中文',
  'zh-Hant': '繁體中文',
};

/// The languages of the settings, as tags such as `de` or `zh-Hant`.
Iterable<String> get offeredLanguages => _languageNames.keys;

/// The own name of the language [tag], or the tag if it has none.
String languageName(String tag) => _languageNames[tag] ?? tag;

/// The language of the app for a user who wants one of [tags], the best first: English if there are no texts in any.
Locale appLocale(Iterable<String> tags) {
  final languages = [for (final locale in AppLocalizations.supportedLocales) locale.languageCode];
  for (final tag in tags) {
    switch (placeLanguage(tag, languages)) {
      case 'zh-Hant':
        return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      case 'zh-Hans':
        return const Locale('zh');
      case final language?:
        return Locale(language);
      case null:
    }
  }
  return englishLocale;
}
