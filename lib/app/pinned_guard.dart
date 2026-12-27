import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// Closes the screens, dialogs and menus that are not for someone the phone was lent to, however they were reached
/// (PIN-3, PIN-5).
class PinnedGuard extends NavigatorObserver {
  /// Follows [_mode]. Messages with buttons are taken away through [_messenger].
  PinnedGuard(this._mode, this._messenger) {
    _mode.addListener(_onChanged);
  }

  final PinnedMode _mode;
  final GlobalKey<ScaffoldMessengerState> _messenger;

  /// What is open, the lowest first.
  final _routes = <Route<dynamic>>[];

  bool _isAllowed(Route<dynamic> route) =>
      route.isFirst ||
      switch (route.settings.name) {
        final name when name == staysWhilePinned.name => true,
        final name when name == onlyWhilePinned.name => _mode.value,
        _ => !_mode.value,
      };

  void _onChanged() {
    // "Undo" would change photos.
    if (_mode.value) _messenger.currentState?.clearSnackBars();
    _close();
  }

  void _close() {
    for (final route in _routes.reversed.toList()) {
      if (route.isActive && !_isAllowed(route)) navigator?.removeRoute(route);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    // Something that began before may open a screen now. The navigator is busy until it is open.
    if (!_isAllowed(route)) scheduleMicrotask(_close);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _routes.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _routes.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _routes.remove(oldRoute);
    if (newRoute != null) didPush(newRoute, null);
  }

  /// Stops following.
  void dispose() => _mode.removeListener(_onChanged);
}
