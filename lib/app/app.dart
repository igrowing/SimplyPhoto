import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simplyphoto/app/home.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/app/theme.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_settings.dart';

/// Root of the app: theme, texts and the main screen.
class SimplyPhotoApp extends StatelessWidget {
  /// Creates the app. The main screen appears when [services] are there.
  const SimplyPhotoApp({required this.services, super.key});

  /// The services of the app.
  final Future<AppServices> services;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: services,
    builder: (context, snapshot) {
      final settings = snapshot.data?.appSettings;
      return ListenableBuilder(
        listenable: settings ?? const AlwaysStoppedAnimation(null),
        builder: (context, _) => _buildApp(snapshot, settings),
      );
    },
  );

  static Widget _buildApp(AsyncSnapshot<AppServices> snapshot, AppSettings? settings) {
    final accent = snapshot.data?.accentColor;
    final language = settings?.language;
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: language == null ? null : Locale(language),
      themeMode: switch (settings?.theme) {
        AppTheme.light => ThemeMode.light,
        AppTheme.dark => ThemeMode.dark,
        AppTheme.system || null => ThemeMode.system,
      },
      theme: buildTheme(Brightness.light, accent: accent),
      darkTheme: buildTheme(Brightness.dark, accent: accent),
      home: switch (snapshot) {
        AsyncSnapshot(:final data?) => Home(services: data),
        AsyncSnapshot(:final error?) => _StartFailed(error: error),
        _ => const Scaffold(),
      },
    );
  }
}

class _StartFailed extends StatelessWidget {
  const _StartFailed({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(AppLocalizations.of(context).startFailed('$error'), textAlign: TextAlign.center),
      ),
    ),
  );
}
