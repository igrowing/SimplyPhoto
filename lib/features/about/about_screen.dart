import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/about/about_links.dart';
import 'package:simplyphoto/features/about/about_parts.dart';
import 'package:simplyphoto/features/about/privacy_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// What the app is, what it may do, and whose work is in it (24).
class AboutScreen extends StatefulWidget {
  /// Creates the page.
  const AboutScreen({required this.photos, required this.loadVersion, required this.openPage, super.key});

  /// Counted for the statistics.
  final PhotoRepository photos;

  /// Reads the version of the app.
  final Future<String> Function() loadVersion;

  /// Opens a link.
  final OpenPage openPage;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  static final _log = Logger('AboutScreen');

  String? _version;
  ({int images, int videos})? _counts;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_readVersion());
    unawaited(_count());
  }

  Future<void> _readVersion() async {
    try {
      final version = await widget.loadVersion();
      if (mounted) setState(() => _version = version);
    } on Exception catch (e, s) {
      _log.severe('The version is not known', e, s);
    }
  }

  Future<void> _count() async {
    try {
      final kinds = (await widget.photos.photos(const FilteredPhotos(PhotoFilter()), SortOrder.initial)).kinds;
      final videos = kinds.where((kind) => kind == PhotoKind.video.index).length;
      if (mounted) setState(() => _counts = (images: kinds.length - videos, videos: videos));
    } on Exception catch (e, s) {
      _log.severe('The photos could not be counted', e, s);
      if (mounted) setState(() => _error = e);
    }
  }

  /// These pages are there while the app is pinned as well (ABO-5).
  void _open(Widget page) => unawaited(
    Navigator.push(context, MaterialPageRoute<void>(settings: staysWhilePinned, builder: (context) => page)),
  );

  Widget _link(String text, Uri page) => AboutPageLink(text, page: page, openPage: widget.openPage);

  /// How to use the app.
  List<Widget> _buildHowTo(AppLocalizations texts) => _buildEntries([
    (texts.howToGallery, texts.howToGalleryText),
    (texts.howToPhoto, texts.howToPhotoText),
    (texts.howToStar, texts.howToStarText),
    (texts.howToSelect, texts.howToSelectText),
    (texts.howToSearch, texts.howToSearchText),
    (texts.howToFilter, texts.howToFilterText),
    (texts.howToAlbums, texts.howToAlbumsText),
    (texts.howToPeople, texts.howToPeopleText),
    (texts.howToMap, texts.howToMapText),
    (texts.howToBin, texts.howToBinText),
    (texts.howToBackup, texts.howToBackupText),
    (texts.howToPin, texts.howToPinText),
  ]);

  List<Widget> _buildPermissions(AppLocalizations texts) => _buildEntries([
    (texts.aboutPermissionPhotos, texts.aboutPermissionPhotosText),
    (texts.aboutPermissionFiles, texts.aboutPermissionFilesText),
    (texts.aboutPermissionLocation, texts.aboutPermissionLocationText),
    (texts.aboutPermissionNotifications, texts.aboutPermissionNotificationsText),
    (texts.aboutPermissionWallpaper, texts.aboutPermissionWallpaperText),
    (texts.aboutPermissionBackground, texts.aboutPermissionBackgroundText),
    (texts.aboutPermissionInternet, texts.aboutPermissionInternetText),
  ]);

  static List<Widget> _buildEntries(List<(String, String)> entries) => [
    for (final (name, text) in entries)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
            TextWithIcons(text),
          ],
        ),
      ),
  ];

  /// Every work in the app that needs or deserves a name (ABO-3).
  List<Widget> _buildCredits(AppLocalizations texts) => [
    for (final (what, author, license, page) in [
      (texts.creditMapData, 'OpenStreetMap contributors', 'ODbL', AboutLinks.openStreetMap),
      (texts.creditMapDesign, 'OpenMapTiles', 'CC BY 4.0', AboutLinks.openMapTiles),
      (texts.creditMapImages, 'OpenFreeMap', 'MIT', AboutLinks.openFreeMap),
      (texts.creditMapEngine, 'MapLibre contributors', 'BSD 2-Clause', AboutLinks.mapLibre),
      (texts.creditPlaces, 'GeoNames', 'CC BY 4.0', AboutLinks.geoNames),
      (texts.creditModel, 'Microsoft', 'MIT', AboutLinks.tinyClip),
      (texts.creditFaceFinder, 'Shiqi Yu', 'MIT', AboutLinks.yuNet),
      (texts.creditFaceComparer, 'Yaoyao Zhong, Weihong Deng', 'Apache 2.0', AboutLinks.sFace),
      (texts.creditModelEngine, 'Google', 'Apache 2.0', AboutLinks.liteRt),
      (texts.creditLabels, 'Google', 'CC BY 4.0', AboutLinks.openImages),
      (texts.creditVideo, 'Google', 'Apache 2.0', AboutLinks.media3),
      (texts.creditOldVideo, 'Dominic Szablewski', 'MIT', AboutLinks.plMpeg),
      (texts.creditFlutter, 'Google', 'BSD 3-Clause', AboutLinks.flutter),
      (texts.creditIcons, 'Google', 'Apache 2.0', AboutLinks.materialIcons),
    ])
      _link(texts.creditLine(what, author, license), page),
  ];

  Widget _buildStatistics(AppLocalizations texts) {
    if (_error case final error?) return Text(texts.aboutStatisticsFailed('$error'));
    final counts = _counts;
    if (counts == null) return const Text('…');
    final (:images, :videos) = counts;
    return Text('${texts.countPhotos(images)}\n${texts.countVideos(videos)}\n${texts.photoCount(images + videos)}');
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final styles = Theme.of(context).textTheme;
    return AboutPage(
      title: kReleaseMode ? texts.aboutTitle : texts.aboutTitleTest,
      ok: texts.ok,
      children: [
        if (_version case final version?) Text(texts.aboutVersion(version), style: styles.bodyMedium),
        Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 8),
          child: Text(texts.aboutPromise, style: styles.titleLarge),
        ),
        Text(texts.aboutPurpose),
        AboutHeading(texts.aboutHowTo),
        ..._buildHowTo(texts),
        AboutHeading(texts.aboutFind),
        Text(texts.aboutFindText),
        AboutHeading(texts.aboutView),
        Text(texts.aboutViewText),
        AboutHeading(texts.aboutOrganize),
        Text(texts.aboutOrganizeText),
        AboutHeading(texts.aboutPrivacy),
        Text(texts.aboutPrivacyText),
        AboutLink(texts.privacyStatement, onTap: () => _open(PrivacyScreen(openPage: widget.openPage))),
        AboutHeading(texts.aboutPermissions),
        ..._buildPermissions(texts),
        AboutHeading(texts.aboutLicense),
        Text(texts.aboutLicenseText),
        _link(texts.licenseText, AboutLinks.license),
        _link(texts.sourceCode, AboutLinks.source),
        AboutHeading(texts.aboutMadeWith),
        ..._buildCredits(texts),
        const SizedBox(height: 24),
        Text(texts.aboutTrademark),
        AboutHeading(texts.aboutStatistics),
        _buildStatistics(texts),
      ],
    );
  }
}
