import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/features/about/about_screen.dart';
import 'package:simplyphoto/features/settings/settings_screen.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Opens the settings.
void openSettings(BuildContext context, AppServices services) => unawaited(
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => SettingsScreen(
        settings: services.appSettings,
        photos: services.photos,
        tagger: services.tagger,
        onBatterySettings: services.device.openBatterySettings,
        problems: services.problems,
        onShareText: services.actions.shareText,
      ),
    ),
  ),
);

/// Opens "About". It is there while the app is pinned too (ABO-5).
void openAbout(BuildContext context, AppServices services) => unawaited(
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: staysWhilePinned,
      builder: (context) => AboutScreen(
        photos: services.photos,
        loadVersion: services.problems.appVersion,
        openPage: services.actions.openPage,
      ),
    ),
  ),
);
