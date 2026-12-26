import 'package:flutter/foundation.dart';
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

/// Photos being selected in a tab.
class Selection {
  /// Creates it.
  const Selection({required this.count, required this.onCancel});

  /// Number of selected photos, more than 0.
  final int count;

  /// Ends selecting.
  final VoidCallback onCancel;
}

/// The main screen: a line of tabs and below it the content of the chosen one (3.1).
class MainScreen extends StatefulWidget {
  /// Creates the main screen. It opens on the Camera tab (TAB-4).
  const MainScreen({required this.builder, required this.selections, required this.results, this.onLeave, super.key});

  /// Builds the content of the tabs.
  final MainTabBuilder builder;

  /// The gallery of each tab in which photos may be selected.
  final ValueListenable<Map<MainTab, Selection>> selections;

  /// The tabs that show the result of a search or filter, which Back ends first (NAV-2).
  final ValueListenable<Set<MainTab>> results;

  /// Closes what is open inside a tab, such as a selection or an album. Called for Back and for a tap on the name of the current
  /// tab (NAV-2, COL-11). Returns whether there was something to close.
  final bool Function(MainTab tab)? onLeave;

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

  Selection? get _selection => widget.selections.value[MainTab.values[_tabs.index]];

  bool _leave() => widget.onLeave?.call(MainTab.values[_tabs.index]) ?? false;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_tabs, widget.selections, widget.results]),
      builder: (context, _) => PopScope<void>(
        canPop:
            _tabs.index == MainTab.camera.index && _selection == null && !widget.results.value.contains(MainTab.camera),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_leave()) _tabs.animateTo(MainTab.camera.index);
        },
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (_selection case final selection?)
                  _SelectionLine(selection: selection)
                else
                  TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    onTap: (_) {
                      // Another tab would be on its way now.
                      if (!_tabs.indexIsChanging) _leave();
                    },
                    tabs: [for (final tab in MainTab.values) Tab(text: _name(tab, texts))],
                  ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    // A swipe on the map moves the map, so there only tapping changes the tab (TAB-2). While
                    // selecting the tab stays (TAB-6).
                    physics: _tabs.index == MainTab.map.index || _selection != null
                        ? const NeverScrollableScrollPhysics()
                        : null,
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

/// Takes the place of the tabs while photos are selected (TAB-6).
class _SelectionLine extends StatelessWidget {
  const _SelectionLine({required this.selection});

  final Selection selection;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return SizedBox(
      // As high as the tabs, so that the photos stay where they are.
      height: kTextTabBarHeight,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(texts.selectedCount(selection.count), style: Theme.of(context).textTheme.titleMedium),
              ),
            ),
            TextButton(onPressed: selection.onCancel, child: Text(texts.cancel)),
          ],
        ),
      ),
    );
  }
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
