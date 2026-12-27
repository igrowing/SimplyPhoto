import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

final _log = Logger('openElsewhere');

/// Hands something to another app, and tells the user if there is none.
Future<void> openElsewhere(BuildContext context, Future<bool> Function() open) async {
  final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
  var isOpen = false;
  try {
    isOpen = await open();
  } on PlatformException catch (e, s) {
    _log.warning('Another app could not be opened', e, s);
  }
  if (!isOpen) messenger.showSnackBar(SnackBar(content: Text(texts.noAppForThis)));
}
