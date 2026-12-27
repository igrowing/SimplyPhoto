import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:simplyphoto/app/kept_tab.dart';
import 'package:simplyphoto/app/selection_line.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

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
  const MainScreen({
    required this.builder,
    required this.selections,
    required this.counts,
    required this.results,
    required this.restingTab,
    this.onLeave,
    super.key,
  });

  /// Builds the content of the tabs.
  final MainTabBuilder builder;

  /// The gallery of each tab in which photos may be selected.
  final ValueListenable<Map<MainTab, Selection>> selections;

  /// How many photos or albums are in a tab, if that is known (TAB-9).
  final ValueListenable<Map<MainTab, int>> counts;

  /// The tabs that show the result of a search or filter, which Back ends first (NAV-2).
  final ValueListenable<Set<MainTab>> results;

  /// Gets the tab the user has come to rest on, `null` while the tabs move (COL-17).
  final ValueNotifier<MainTab?> restingTab;

  /// Closes what is open inside a tab, such as a selection or an album. Called for Back and for a tap on the name of the current
  /// tab (NAV-2, COL-11). Returns whether there was something to close.
  final bool Function(MainTab tab)? onLeave;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with TickerProviderStateMixin {
  /// The tabs shown. There is no map while the app is pinned (TAB-8).
  List<MainTab> _shown = MainTab.values;
  late TabController _tabs = _createTabs(0);

  TabController _createTabs(int index) {
    final tabs = TabController(length: _shown.length, initialIndex: index, vsync: this);
    tabs.animation?.addListener(_followRest);
    return tabs..addListener(_followRest);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = PinnedScope.of(context) ? const [MainTab.camera, MainTab.albums] : MainTab.values;
    if (shown.length == _shown.length) return;
    final (old, tab) = (_tabs, _tab);
    _shown = shown;
    _tabs = _createTabs(shown.contains(tab) ? shown.indexOf(tab) : 0);
    // The widgets below still listen to the old one now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
      if (mounted) _followRest();
    });
  }

  MainTab get _tab => _shown[_tabs.index];

  void _followRest() {
    final place = _tabs.animation?.value ?? _tabs.index.toDouble();
    widget.restingTab.value = place == _tabs.index && !_tabs.indexIsChanging ? _tab : null;
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Selection? get _selection => widget.selections.value[_tab];

  bool _leave() => widget.onLeave?.call(_tab) ?? false;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_tabs, widget.selections, widget.counts, widget.results]),
      builder: (context, _) => PopScope<void>(
        canPop: _tab == MainTab.camera && _selection == null && !widget.results.value.contains(MainTab.camera),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_leave()) _tabs.animateTo(_shown.indexOf(MainTab.camera));
        },
        child: Scaffold(
          // The keyboard is only used on the map, which it covers instead of moving it.
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (_selection case final selection?)
                  SelectionLine(count: selection.count, onCancel: selection.onCancel)
                else
                  TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    onTap: (_) {
                      // Another tab would be on its way now.
                      if (!_tabs.indexIsChanging) _leave();
                    },
                    tabs: [for (final tab in _shown) Tab(text: _title(tab, texts))],
                  ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    // A swipe on the map moves the map, so there only tapping changes the tab (TAB-2). While
                    // selecting the tab stays (TAB-6).
                    physics: _tab == MainTab.map || _selection != null ? const NeverScrollableScrollPhysics() : null,
                    children: [
                      for (final tab in _shown)
                        KeptTab(
                          key: ValueKey(tab),
                          child: widget.builder(context, tab, (next) => _tabs.animateTo(_shown.indexOf(next))),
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

  String _title(MainTab tab, AppLocalizations texts) {
    final (name, count) = (_name(tab, texts), widget.counts.value[tab] ?? 0);
    if (count == 0) return name;
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(count);
    return texts.albumHeading(name, number);
  }

  static String _name(MainTab tab, AppLocalizations texts) => switch (tab) {
    MainTab.camera => texts.tabCamera,
    MainTab.albums => texts.tabAlbums,
    MainTab.map => texts.tabMap,
  };
}
