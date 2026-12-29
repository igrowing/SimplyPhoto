import 'package:flutter/material.dart';
import 'package:simplyphoto/features/about/about_links.dart';
import 'package:simplyphoto/features/about/about_parts.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The parts of the privacy statement. `PRIVACY.md` has the same words (ABO-6).
List<({String title, String text, (String, Uri)? link})> privacyParts(AppLocalizations texts) => [
  (title: texts.privacyPhotosTitle, text: texts.privacyPhotos, link: null),
  (title: texts.privacyFacesTitle, text: texts.privacyFaces, link: null),
  (title: texts.privacyMapTitle, text: texts.privacyMap, link: (texts.privacyMapLink, AboutLinks.openFreeMapPrivacy)),
  (
    title: texts.privacyAddressTitle,
    text: texts.privacyAddress,
    link: (texts.privacyAddressLink, AboutLinks.googlePrivacy),
  ),
  (title: texts.privacyLocationTitle, text: texts.privacyLocation, link: null),
  (title: texts.privacySharingTitle, text: texts.privacySharing, link: null),
  (title: texts.privacyNothingTitle, text: texts.privacyNothing, link: null),
];

/// What the app does with the user's data (ABO-7).
class PrivacyScreen extends StatelessWidget {
  /// Creates the page.
  const PrivacyScreen({required this.openPage, super.key});

  /// Opens a link.
  final OpenPage openPage;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AboutPage(
      title: texts.privacyStatement,
      ok: texts.ok,
      children: [
        for (final (:title, :text, :link) in privacyParts(texts)) ...[
          AboutHeading(title),
          Text(text),
          if (link case (final name, final page)) AboutPageLink(name, page: page, openPage: openPage),
        ],
      ],
    );
  }
}
