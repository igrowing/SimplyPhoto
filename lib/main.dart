import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/services.dart';

void main() {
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
  runApp(SimplyPhotoApp(services: AppServices.open()));
}
