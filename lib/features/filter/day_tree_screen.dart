import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:logging/logging.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/message_view.dart';

/// A tree of the years, months and days with photos (13.4). Returns the chosen period as a [DayRange].
class DayTreeScreen extends StatefulWidget {
  /// Creates the tree for the date taken, or for the date modified.
  const DayTreeScreen({required this.photos, required this.byTaken, required this.onShowIn, super.key});

  /// The library.
  final PhotoRepository photos;

  /// Whether it is about the date taken.
  final bool byTaken;

  /// Shows the photos of a period in another view (FOL-14).
  final Future<void> Function(BuildContext context, PhotoFilter filter) onShowIn;

  @override
  State<DayTreeScreen> createState() => _DayTreeScreenState();
}

class _DayTreeScreenState extends State<DayTreeScreen> {
  static final _log = Logger('DayTreeScreen');

  Map<DateTime, int>? _days;
  bool _hasFailed = false;
  int? _openYear;
  int? _openMonth;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final days = await widget.photos.days(byTaken: widget.byTaken);
      if (mounted) setState(() => _days = days);
    } on Exception catch (e, s) {
      _log.severe('The days with photos could not be read', e, s);
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  Widget _buildRow({
    required String title,
    required int count,
    required int depth,
    required DayRange range,
    bool? isOpen,
    VoidCallback? onToggle,
  }) {
    void showIn() =>
        unawaited(widget.onShowIn(context, widget.byTaken ? PhotoFilter(taken: range) : PhotoFilter(modified: range)));

    final numbers = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag());
    return ListTile(
      contentPadding: EdgeInsetsDirectional.only(start: 8.0 + depth * 24, end: 4),
      leading: isOpen == null
          ? const SizedBox(width: 48)
          : IconButton(
              icon: Icon(isOpen ? Icons.expand_less : Icons.expand_more),
              tooltip: isOpen
                  ? MaterialLocalizations.of(context).expandedIconTapHint
                  : MaterialLocalizations.of(context).collapsedIconTapHint,
              onPressed: onToggle,
            ),
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(numbers.format(count)),
          IconButton(
            icon: const Icon(Icons.visibility_outlined),
            tooltip: AppLocalizations.of(context).showIn,
            onPressed: showIn,
          ),
        ],
      ),
      onTap: () => Navigator.pop(context, range),
      onLongPress: showIn,
    );
  }

  List<Widget> _buildTree(Map<DateTime, int> days) {
    final language = Localizations.localeOf(context).toLanguageTag();
    final (years, months) = (<int, int>{}, <int, int>{});
    final newestFirst = days.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final day in newestFirst) {
      final count = days[day] ?? 0;
      years.update(day.year, (sum) => sum + count, ifAbsent: () => count);
      if (day.year == _openYear) months.update(day.month, (sum) => sum + count, ifAbsent: () => count);
    }
    return [
      for (final MapEntry(key: year, value: count) in years.entries) ...[
        _buildRow(
          title: '$year',
          count: count,
          depth: 0,
          range: DayRange(from: DateTime.utc(year), to: DateTime.utc(year, 12, 31)),
          isOpen: year == _openYear,
          // One branch is open at a time.
          onToggle: () => setState(() {
            _openYear = year == _openYear ? null : year;
            _openMonth = null;
          }),
        ),
        if (year == _openYear)
          for (final MapEntry(key: month, value: count) in months.entries) ...[
            _buildRow(
              title: DateFormat.MMMM(language).format(DateTime(year, month)),
              count: count,
              depth: 1,
              // Day 0 is the last one of the month before.
              range: DayRange(from: DateTime.utc(year, month), to: DateTime.utc(year, month + 1, 0)),
              isOpen: month == _openMonth,
              onToggle: () => setState(() => _openMonth = month == _openMonth ? null : month),
            ),
            if (month == _openMonth)
              for (final day in newestFirst)
                if (day.year == year && day.month == month)
                  _buildRow(
                    title: DateFormat.MMMEd(language).format(day),
                    count: days[day] ?? 0,
                    depth: 2,
                    range: DayRange(from: day, to: day),
                  ),
          ],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final days = _days;
    return Scaffold(
      appBar: AppBar(title: Text(widget.byTaken ? texts.fieldDate : texts.sortModified)),
      body: SafeArea(
        child: days == null
            ? (_hasFailed ? MessageView(icon: Icons.error_outline, text: texts.photosFailed) : const SizedBox.expand())
            : days.isEmpty
            ? MessageView(icon: Icons.event_busy_outlined, text: texts.nothingToShow)
            : ListView(children: _buildTree(days)),
      ),
    );
  }
}
