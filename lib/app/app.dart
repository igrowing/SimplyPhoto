import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simplyphoto/app/home.dart';
import 'package:simplyphoto/app/pinned_guard.dart';
import 'package:simplyphoto/app/services.dart';
import 'package:simplyphoto/app/theme.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/app_language.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Root of the app: theme, texts and the main screen.
class SimplyPhotoApp extends StatefulWidget {
  /// Creates the app. The main screen appears when [services] are there.
  const SimplyPhotoApp({required this.services, this.home = _buildHome, super.key});

  /// The services of the app.
  final Future<AppServices> services;

  /// Builds the main screen.
  final Widget Function(AppServices services) home;

  static Widget _buildHome(AppServices services) => Home(services: services);

  @override
  State<SimplyPhotoApp> createState() => _SimplyPhotoAppState();
}

class _SimplyPhotoAppState extends State<SimplyPhotoApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  PinnedGuard? _guard;

  @override
  void dispose() {
    _guard?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: widget.services,
    builder: (context, snapshot) {
      final settings = snapshot.data?.appSettings;
      return ListenableBuilder(
        listenable: settings ?? const AlwaysStoppedAnimation(null),
        builder: (context, _) => _buildApp(snapshot, settings),
      );
    },
  );

  Widget _buildApp(AsyncSnapshot<AppServices> snapshot, AppSettings? settings) {
    final pinned = snapshot.data?.pinned;
    if (pinned != null) _guard ??= PinnedGuard(pinned, _messenger);
    final accent = snapshot.data?.accentColor;
    final language = settings?.language;
    return MaterialApp(
      scaffoldMessengerKey: _messenger,
      navigatorObservers: [?_guard],
      builder: (context, child) => PinnedScope(
        mode: pinned,
        child: MessagePlace(child: child ?? const SizedBox.shrink()),
      ),
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: language == null ? null : appLocale([language]),
      localeListResolutionCallback: (locales, _) =>
          appLocale([for (final locale in locales ?? const <Locale>[]) locale.toLanguageTag()]),
      themeMode: switch (settings?.theme) {
        AppTheme.light => ThemeMode.light,
        AppTheme.dark => ThemeMode.dark,
        AppTheme.system || null => ThemeMode.system,
      },
      theme: buildTheme(Brightness.light, accent: accent),
      darkTheme: buildTheme(Brightness.dark, accent: accent),
      home: switch (snapshot) {
        AsyncSnapshot(:final data?) => widget.home(data),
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
