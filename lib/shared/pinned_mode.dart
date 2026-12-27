import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/platform/pinning_service.dart';
import 'package:simplyphoto/shared/menu_sheet.dart';

/// Whether the app is pinned, so that someone else may hold the phone (23).
class PinnedMode extends ValueNotifier<bool> {
  /// Follows [_service].
  PinnedMode(this._service) : super(false) {
    _states = _service.states.listen(
      (isPinned) => value = isPinned,
      onError: (Object e, StackTrace s) => _log.severe('It is not known whether the app is pinned', e, s),
    );
  }

  static final _log = Logger('PinnedMode');

  final PinningService _service;
  late final StreamSubscription<bool> _states;

  /// Whether the phone is used with gestures. If that is not known, `false`: the help for buttons names more ways.
  Future<bool> hasGestures() async {
    try {
      return await _service.hasGestures();
    } on PlatformException catch (e, s) {
      _log.warning('It is not known how the phone is used', e, s);
      return false;
    }
  }

  @override
  void dispose() {
    unawaited(_states.cancel());
    super.dispose();
  }
}

/// Lets every screen know whether the app is pinned (PIN-1).
class PinnedScope extends InheritedNotifier<PinnedMode> {
  /// Tells [child] the state of [mode].
  const PinnedScope({required PinnedMode? mode, required super.child, super.key}) : super(notifier: mode);

  /// Whether the app is pinned. The widget of [context] is built again when that changes.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PinnedScope>()?.notifier?.value ?? false;

  /// The state without following it, for callbacks.
  static PinnedMode? read(BuildContext context) => context.getInheritedWidgetOfExactType<PinnedScope>()?.notifier;
}

/// Marks a route that may be open while the app is pinned. Every other one is closed (PIN-5).
const staysWhilePinned = RouteSettings(name: 'staysWhilePinned');

/// Marks a route that has a meaning only while the app is pinned.
const onlyWhilePinned = RouteSettings(name: 'onlyWhilePinned');

/// The menu while the app is pinned: [items], "About", and how to unpin (PIN-4). An item returns what is to be done.
Future<void> showPinnedMenu(
  BuildContext context, {
  required VoidCallback onAbout,
  List<Widget> items = const [],
}) async {
  final texts = AppLocalizations.of(context);
  final chosen = await showMenuSheet<VoidCallback>(
    context,
    route: onlyWhilePinned,
    children: [
      ...items,
      Builder(
        builder: (sheet) => ListTile(
          leading: const Icon(Icons.help_outline),
          title: Text(texts.about),
          onTap: () => Navigator.pop(sheet, onAbout),
        ),
      ),
      Builder(
        builder: (sheet) => ListTile(
          leading: const Icon(Icons.push_pin_outlined),
          title: Text(texts.howToUnpin),
          onTap: () => Navigator.pop(sheet, () => unawaited(_explainUnpinning(context))),
        ),
      ),
    ],
  );
  if (context.mounted) chosen?.call();
}

Future<void> _explainUnpinning(BuildContext context) async {
  final hasGestures = await PinnedScope.read(context)?.hasGestures() ?? false;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    routeSettings: onlyWhilePinned,
    builder: (context) {
      final texts = AppLocalizations.of(context);
      return AlertDialog(
        title: Text(texts.howToUnpin),
        content: SingleChildScrollView(
          child: Text('${hasGestures ? texts.unpinWithGestures : texts.unpinWithButtons}\n\n${texts.unpinScreenLock}'),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(texts.ok))],
      );
    },
  );
}
