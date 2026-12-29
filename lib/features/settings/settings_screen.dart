import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/features/settings/camera_folders_screen.dart';
import 'package:simplyphoto/features/settings/hidden_albums_screen.dart';
import 'package:simplyphoto/features/settings/problem_reports_screen.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/album_questions.dart';
import 'package:simplyphoto/shared/app_language.dart';
import 'package:simplyphoto/shared/app_settings.dart';
import 'package:simplyphoto/shared/auto_tagger.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';
import 'package:simplyphoto/shared/problem_reports.dart';

/// Position of the slider for "never", one beyond the longest time offered.
const _neverPosition = 11;

/// The settings of the app (22). A change takes effect at once.
class SettingsScreen extends StatefulWidget {
  /// Creates the screen.
  const SettingsScreen({
    required this.settings,
    required this.photos,
    required this.tagger,
    required this.onBatterySettings,
    required this.problems,
    required this.onShareText,
    super.key,
  });

  /// The values.
  final AppSettings settings;

  /// The library, for its folders and its rebuild.
  final PhotoRepository photos;

  /// Recognizes what is in the photos.
  final AutoTagger tagger;

  /// Opens the page of the system where work in the background is allowed.
  final AsyncCallback onBatterySettings;

  /// Reports of crashes.
  final ProblemReports problems;

  /// Passes the text of a report on.
  final ShareText onShareText;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static final _log = Logger('SettingsScreen');

  bool _isRebuilding = false;
  bool _hasAddresses = false;
  bool _hasFaces = false;
  bool _hidesPeople = false;
  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    unawaited(_findAddresses());
    unawaited(_findFaces());
    // Faces may be found while the screen is open.
    _changes = widget.photos.changes.listen((_) => unawaited(_findFaces()));
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  AppSettings get _settings => widget.settings;

  static String _seconds(Duration time, AppLocalizations texts) {
    final value = time.inMilliseconds / 1000;
    return texts.secondsValue(value == value.roundToDouble() ? '${value.round()}' : '$value');
  }

  static String _themeName(AppTheme theme, AppLocalizations texts) => switch (theme) {
    AppTheme.system => texts.asSystem,
    AppTheme.light => texts.themeLight,
    AppTheme.dark => texts.themeDark,
  };

  /// Lets the user choose one of [values]. The record keeps "nothing chosen" apart from the value `null`.
  Future<void> _choose<T>(String title, List<(T, String)> values, T current, Future<void> Function(T) set) async {
    final chosen = await showMenuSheet<(T,)>(
      context,
      title: title,
      children: [
        for (final (value, name) in values)
          Builder(
            builder: (context) => ListTile(
              title: Text(name),
              selected: value == current,
              trailing: value == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, (value,)),
            ),
          ),
      ],
    );
    if (chosen != null) await set(chosen.$1);
  }

  Future<void> _findAddresses() async {
    try {
      final hasAddresses = await widget.photos.hasAddresses();
      if (mounted) setState(() => _hasAddresses = hasAddresses);
    } on Exception catch (e, s) {
      _log.severe('It is not known whether there are addresses', e, s);
    }
  }

  Future<void> _deleteAddresses() async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    final agreed = await askWhether(
      context,
      title: texts.deleteAddressesQuestion,
      action: texts.delete,
      text: texts.deleteAddressesText,
    );
    if (!agreed) return;
    await widget.photos.deleteAddresses();
    messenger.showSnackBar(SnackBar(content: Text(texts.addressesDeleted)));
    await _findAddresses();
  }

  Future<void> _findFaces() async {
    try {
      final (hasFaces, people) = await (widget.photos.people.hasData(), widget.photos.people.contents()).wait;
      if (!mounted) return;
      setState(() {
        _hasFaces = hasFaces;
        _hidesPeople = people.any((person) => person.isHidden);
      });
    } on Exception catch (e, s) {
      _log.severe('It is not known whether there is face data', e, s);
    }
  }

  /// Deletes all faces, persons and names (PEO-15).
  Future<void> _deleteFaces() async {
    final (messenger, texts) = (ScaffoldMessenger.of(context), AppLocalizations.of(context));
    final agreed = await askWhether(
      context,
      title: texts.deleteFacesQuestion,
      action: texts.delete,
      text: texts.deleteFacesText,
    );
    if (!agreed) return;
    var message = texts.facesDeleted;
    try {
      await widget.photos.people.deleteAll();
    } on Exception catch (e, s) {
      _log.severe('The face data could not be deleted', e, s);
      message = texts.actionFailed;
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
    await _findFaces();
  }

  Future<void> _rebuild() async {
    final texts = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(texts.rebuild),
        content: SingleChildScrollView(child: Text(texts.rebuildText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(texts.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(texts.rebuildButton)),
        ],
      ),
    );
    if (!(agreed ?? false) || !mounted) return;
    setState(() => _isRebuilding = true);
    messenger.showSnackBar(SnackBar(content: Text(texts.rebuildStarted)));
    final time = Stopwatch()..start();
    String message;
    try {
      await widget.photos.rebuild();
      message = texts.rebuildDone((time.elapsedMilliseconds / 1000).ceil());
    }
    // The outer edge of the task: whatever happened, the user is told.
    // ignore: avoid_catches_without_on_clauses
    catch (e, s) {
      _log.severe('The library could not be rebuilt', e, s);
      message = texts.rebuildFailed;
    }
    // Also after the screen was left.
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
    if (mounted) setState(() => _isRebuilding = false);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(texts.settings)),
      body: ListenableBuilder(
        listenable: Listenable.merge([_settings, widget.problems]),
        builder: (context, _) {
          final language = _settings.language;
          final delay = _settings.toolbarDelay;
          return ListView(
            padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
            children: [
              _Group(texts.groupAppearance),
              ListTile(
                title: Row(
                  children: [
                    const Icon(Icons.translate),
                    const SizedBox(width: 8),
                    Flexible(child: Text(texts.language)),
                  ],
                ),
                subtitle: Text(language == null ? texts.asSystem : languageName(language)),
                onTap: () => unawaited(
                  _choose<String?>(
                    texts.language,
                    [(null, texts.asSystem), for (final tag in offeredLanguages) (tag, languageName(tag))],
                    language,
                    _settings.setLanguage,
                  ),
                ),
              ),
              ListTile(
                title: Text(texts.theme),
                subtitle: Text(_themeName(_settings.theme, texts)),
                onTap: () => unawaited(
                  _choose(
                    texts.theme,
                    [for (final theme in AppTheme.values) (theme, _themeName(theme, texts))],
                    _settings.theme,
                    _settings.setTheme,
                  ),
                ),
              ),
              _Group(texts.groupPhotos),
              _SliderTile(
                title: texts.slideshowInterval,
                // In half seconds.
                value: _settings.slideshowInterval.inMilliseconds ~/ 500,
                min: 1,
                max: 20,
                nameOf: (value) => _seconds(Duration(milliseconds: value * 500), texts),
                onChanged: (value) => _settings.setSlideshowInterval(Duration(milliseconds: value * 500)),
              ),
              SwitchListTile(
                title: Text(texts.panAndZoom),
                subtitle: Text(texts.panAndZoomHint),
                value: _settings.pansAndZooms,
                onChanged: (value) => unawaited(_settings.setPansAndZooms(value: value)),
              ),
              _SliderTile(
                title: texts.toolbarDelay,
                value: delay?.inSeconds ?? _neverPosition,
                min: 1,
                max: _neverPosition,
                nameOf: (value) => value == _neverPosition ? texts.never : _seconds(Duration(seconds: value), texts),
                onChanged: (value) =>
                    _settings.setToolbarDelay(value == _neverPosition ? null : Duration(seconds: value)),
              ),
              _SliderTile(
                title: texts.photoGap,
                value: _settings.photoGap,
                min: 0,
                max: AppSettings.largestGap,
                nameOf: texts.pixels,
                onChanged: _settings.setPhotoGap,
              ),
              SwitchListTile(
                title: Text(texts.showVideos),
                value: _settings.library.showVideos,
                onChanged: (shown) => unawaited(_settings.setLibrary(_settings.library.withVideos(shown: shown))),
              ),
              _Group(texts.groupAlbums),
              ListTile(
                title: Text(texts.cameraFolders),
                onTap: () => unawaited(
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (context) => CameraFoldersScreen(settings: _settings, photos: widget.photos),
                    ),
                  ),
                ),
              ),
              if (_settings.library.hidesAlbums || _settings.albums.hiddenFromAll.isNotEmpty || _hidesPeople)
                ListTile(
                  title: Text(texts.hiddenAlbums),
                  onTap: () => unawaited(
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (context) => HiddenAlbumsScreen(settings: _settings, photos: widget.photos),
                      ),
                    ),
                  ),
                ),
              _Group(texts.groupTagging),
              SwitchListTile(
                title: Text(texts.recognizePhotos),
                subtitle: Text(texts.recognizePhotosHint),
                value: _settings.recognizesPhotos,
                onChanged: (value) => unawaited(_settings.setRecognizesPhotos(value: value)),
              ),
              SwitchListTile(
                title: Text(texts.groupFaces),
                subtitle: Text(texts.groupFacesHint),
                value: _settings.groupsFaces,
                onChanged: (value) => unawaited(_settings.setGroupsFaces(value: value)),
              ),
              ListTile(title: Text(texts.deleteFaces), enabled: _hasFaces, onTap: () => unawaited(_deleteFaces())),
              SwitchListTile(
                title: Text(texts.onlyCharging),
                value: _settings.recognizesOnlyCharging,
                onChanged: _settings.recognizesPhotos || _settings.groupsFaces
                    ? (value) => unawaited(_settings.setRecognizesOnlyCharging(value: value))
                    : null,
              ),
              _TaggingTile(tagger: widget.tagger, onBatterySettings: widget.onBatterySettings),
              _Group(texts.groupAddresses),
              SwitchListTile(
                title: Text(texts.lookUpAddresses),
                subtitle: Text(texts.lookUpAddressesHint),
                value: _settings.looksUpAddresses,
                onChanged: (value) => unawaited(_settings.setLooksUpAddresses(value: value)),
              ),
              ListTile(
                title: Text(texts.deleteAddresses),
                enabled: _hasAddresses,
                onTap: () => unawaited(_deleteAddresses()),
              ),
              _Group(texts.groupMaintenance),
              ListTile(
                title: Text(texts.rebuild),
                enabled: !_isRebuilding,
                trailing: _isRebuilding
                    ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3))
                    : null,
                onTap: () => unawaited(_rebuild()),
              ),
              if (widget.problems.reports.isNotEmpty)
                ListTile(
                  title: Text(texts.problemReports),
                  onTap: () => unawaited(
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (context) =>
                            ProblemReportsScreen(problems: widget.problems, onShare: widget.onShareText),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// How far the recognition is and what it is doing (SET-2).
class _TaggingTile extends StatelessWidget {
  const _TaggingTile({required this.tagger, required this.onBatterySettings});

  final AutoTagger tagger;
  final AsyncCallback onBatterySettings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tagger,
    builder: (context, _) {
      final texts = AppLocalizations.of(context);
      final AutoTagger(:state, :progress) = tagger;
      if (state == TaggingState.off) return const SizedBox.shrink();
      return ListTile(
        title: Text(progress == null ? texts.taggingProgress : texts.photosScanned(progress.done, progress.total)),
        subtitle: Text(switch (state) {
          TaggingState.complete => texts.taggingComplete,
          TaggingState.scanning => texts.taggingScanning,
          TaggingState.soon || TaggingState.off => texts.taggingSoon,
          TaggingState.charger => texts.taggingCharger,
          TaggingState.cooling => texts.taggingCooling,
          TaggingState.restricted => texts.taggingRestricted,
          TaggingState.broken => texts.taggingBroken,
        }),
        trailing: state == TaggingState.restricted ? const Icon(Icons.open_in_new) : null,
        onTap: state == TaggingState.restricted ? () => unawaited(onBatterySettings()) : null,
      );
    },
  );
}

class _Group extends StatelessWidget {
  const _Group(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 24, 16, 4),
        child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
      ),
    );
  }
}

/// A whole number that is chosen with a slider, so that no invalid one can be entered (SET-1, SET-4).
class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.nameOf,
    required this.onChanged,
  });

  final String title;
  final int value;
  final int min;
  final int max;
  final String Function(int value) nameOf;
  final Future<void> Function(int value) onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      children: [
        // The slider says the same.
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.bodyLarge)),
                Text(nameOf(value)),
              ],
            ),
          ),
        ),
        Semantics(
          label: title,
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            semanticFormatterCallback: (value) => nameOf(value.round()),
            onChanged: (next) {
              if (next.round() != value) unawaited(onChanged(next.round()));
            },
          ),
        ),
      ],
    ),
  );
}
