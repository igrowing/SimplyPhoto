import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:simplyphoto/app/kept_tab.dart';
import 'package:simplyphoto/app/tab_trail.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';
import 'package:simplyphoto/shared/top_line.dart';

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

/// Photos or albums being selected in a tab.
class Selection {
  /// Creates it.
  const Selection({required this.count, required this.onCancel});

  /// How many are selected, more than 0.
  final int count;

  /// Ends selecting.
  final VoidCallback onCancel;
}

/// Photos or albums that lie above the first content of a tab: an opened album, or what a search or filter found.
class Heading {
  /// Creates it.
  const Heading({required this.name, required this.content});

  /// Name of what is shown.
  final String name;

  /// What is shown.
  final HeadedContent content;
}

/// The main screen: a line of tabs and below it the content of the chosen one (3.1).
///
/// While something is open or selected inside the tab, another line of the same height takes the place of the tabs, so
/// that they do not promise to be one tap away (TAB-6, GAL-37).
class MainScreen extends StatefulWidget {
  /// Creates the main screen. It opens on the Camera tab (TAB-4).
  const MainScreen({
    required this.builder,
    required this.selections,
    required this.counts,
    required this.headingOf,
    required this.headings,
    required this.restingTab,
    this.onLeave,
    super.key,
  });

  /// Builds the content of the tabs.
  final MainTabBuilder builder;

  /// What is selected in each tab.
  final ValueListenable<Map<MainTab, Selection>> selections;

  /// How many photos or albums are in a tab, if that is known (TAB-9).
  final ValueListenable<Map<MainTab, int>> counts;

  /// What is open inside a tab, `null` if that is the first content of the tab. Back ends it first (NAV-2).
  final Heading? Function(BuildContext context, MainTab tab) headingOf;

  /// Notifies when [headingOf] may have another answer.
  final Listenable headings;

  /// Gets the tab the user has come to rest on, `null` while the tabs move (COL-17).
  final ValueNotifier<MainTab?> restingTab;

  /// Closes what is open inside a tab, such as a selection or an album (NAV-2, COL-11). Returns whether there was
  /// something to close.
  final bool Function(MainTab tab)? onLeave;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with TickerProviderStateMixin {
  /// The tabs shown. There is no map while the app is pinned (TAB-8).
  List<MainTab> _shown = MainTab.values;
  late TabController _tabs = _createTabs(0);
  final _trail = TabTrail(MainTab.camera);

  TabController _createTabs(int index) {
    final tabs = TabController(length: _shown.length, initialIndex: index, vsync: this);
    tabs.animation?.addListener(_followRest);
    return tabs
      ..addListener(_followRest)
      ..addListener(() => _trail.visit(_shown[tabs.index]));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = PinnedScope.of(context) ? const [MainTab.camera, MainTab.albums] : MainTab.values;
    if (shown.length == _shown.length) return;
    final (old, tab) = (_tabs, _tab);
    _shown = shown;
    _tabs = _createTabs(shown.contains(tab) ? shown.indexOf(tab) : 0);
    MainTab.values.where((tab) => !shown.contains(tab)).forEach(_trail.forget);
    _trail.visit(_tab);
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
      listenable: Listenable.merge([_tabs, widget.selections, widget.counts, widget.headings]),
      builder: (context, _) {
        final (selection, heading) = (_selection, widget.headingOf(context, _tab));
        return PopScope<void>(
          canPop: _tab == MainTab.camera && selection == null && heading == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !_leave()) _tabs.animateTo(_shown.indexOf(_trail.previous ?? MainTab.camera));
          },
          child: Scaffold(
            // The keyboard is only used on the map, which it covers instead of moving it.
            resizeToAvoidBottomInset: false,
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  if (selection != null)
                    SelectionLine(count: selection.count, onCancel: selection.onCancel)
                  else if (heading != null)
                    HeadingLine(name: heading.name, content: heading.content, onBack: _leave)
                  else
                    TabBar(
                      controller: _tabs,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [for (final tab in _shown) Tab(text: _title(tab, texts))],
                    ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabs,
                      // A swipe on the map moves the map, so there only tapping changes the tab (TAB-2). Without the
                      // tabs to be seen the tab stays (TAB-6).
                      physics: _tab == MainTab.map || selection != null || heading != null
                          ? const NeverScrollableScrollPhysics()
                          : null,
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
        );
      },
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
