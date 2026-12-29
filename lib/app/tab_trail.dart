/// The tabs that lead back from the one the user is in (TAB-5).
class TabTrail<T> {
  /// Begins in the tab [_first], from where nothing leads back.
  TabTrail(this._first);

  final T _first;
  late final _tabs = [_first];

  /// The tab the user came from, `null` in the first one.
  T? get previous => _tabs.length < 2 ? null : _tabs[_tabs.length - 2];

  /// The user is in [tab] now. If it was on the way already, what came after it is forgotten.
  void visit(T tab) {
    final index = _tabs.indexOf(tab);
    if (index < 0) return _tabs.add(tab);
    _tabs.removeRange(index + 1, _tabs.length);
  }

  /// Forgets a [tab] that is not shown any more. The first one always is.
  void forget(T tab) {
    if (tab != _first) _tabs.remove(tab);
  }
}
