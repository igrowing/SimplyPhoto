import 'package:flutter/material.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';

/// The tabs of the main screen, in the order shown (TAB-1).
enum MainTab {
  /// Photos of the phone's camera.
  camera,

  /// All albums.
  albums,

  /// Photos on a map.
  map,
}

/// Builds the content of a tab. `showTab` changes to another one.
typedef MainTabBuilder = Widget Function(BuildContext context, MainTab tab, void Function(MainTab tab) showTab);

/// The main screen: a line of tabs and below it the content of the chosen one (3.1).
class MainScreen extends StatefulWidget {
  /// Creates the main screen. It opens on the Camera tab (TAB-4).
  const MainScreen({required this.builder, super.key});

  /// Builds the content of the tabs.
  final MainTabBuilder builder;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: MainTab.values.length, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: _tabs,
      builder: (context, _) => PopScope<void>(
        canPop: _tabs.index == MainTab.camera.index,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _tabs.animateTo(MainTab.camera.index);
        },
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final tab in MainTab.values) Tab(text: _name(tab, texts))],
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    // A swipe on the map moves the map, so there only tapping changes the tab (TAB-2).
                    physics: _tabs.index == MainTab.map.index ? const NeverScrollableScrollPhysics() : null,
                    children: [
                      for (final tab in MainTab.values)
                        _KeptTab(
                          key: ValueKey(tab),
                          child: widget.builder(context, tab, (next) => _tabs.animateTo(next.index)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _name(MainTab tab, AppLocalizations texts) => switch (tab) {
    MainTab.camera => texts.tabCamera,
    MainTab.albums => texts.tabAlbums,
    MainTab.map => texts.tabMap,
  };
}

/// Keeps a tab as it was left while another one is shown (TAB-3).
class _KeptTab extends StatefulWidget {
  const _KeptTab({required this.child, super.key});

  final Widget child;

  @override
  State<_KeptTab> createState() => _KeptTabState();
}

class _KeptTabState extends State<_KeptTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
