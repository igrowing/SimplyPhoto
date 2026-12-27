import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The texts of all labels of [vocabulary] in the language of [own], and those of [english] for the search (AUT-5).
LabelTexts labelTexts(LabelVocabulary vocabulary, {required AppLocalizations own, required AppLocalizations english}) {
  Map<String, List<String>> of(AppLocalizations texts) => {
    for (final label in vocabulary.names)
      label: [
        for (final word in vocabulary.withGeneral([label])) texts.labelName(word),
      ],
  };
  return LabelTexts(own: of(own), english: of(english));
}
