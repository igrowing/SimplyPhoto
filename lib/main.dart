import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/library_services.dart';
import 'package:simplyphoto/app/pick_screen.dart';
import 'package:simplyphoto/app/services.dart';

void main() {
  _begin();
  runApp(SimplyPhotoApp(services: AppServices.open(isApp: true)));
}

/// Started when another app asks for a photo or a position (GAL-33, GAL-34).
@pragma('vm:entry-point')
void pickMain() {
  _begin();
  runApp(
    SimplyPhotoApp(
      services: AppServices.open(isApp: false),
      home: (services) => PickHome(services: services),
    ),
  );
}

/// Started by the system while the app is closed, to look for new photos (AUT-13). There is no screen.
@pragma('vm:entry-point')
void backgroundMain() {
  _begin();
  unawaited(LibraryServices.open());
}

void _begin() {
  WidgetsFlutterBinding.ensureInitialized();
  Logger.root.level = kReleaseMode ? Level.WARNING : Level.INFO;
  // The one place where log messages leave the loggers.
  Logger.root.onRecord.listen(
    (record) => developer.log(
      record.message,
      name: record.loggerName,
      level: record.level.value,
      error: record.error,
      stackTrace: record.stackTrace,
    ),
  );
}
