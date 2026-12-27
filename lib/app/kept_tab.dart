import 'package:flutter/widgets.dart';

/// Keeps a tab as it was left while another one is shown (TAB-3).
class KeptTab extends StatefulWidget {
  /// Keeps [child].
  const KeptTab({required this.child, super.key});

  /// The content of the tab.
  final Widget child;

  @override
  State<KeptTab> createState() => _KeptTabState();
}

class _KeptTabState extends State<KeptTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
