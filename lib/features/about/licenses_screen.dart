import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:simplyphoto/features/about/license_list.dart';
import 'package:simplyphoto/l10n/app_localizations.dart';
import 'package:simplyphoto/shared/message_view.dart';
import 'package:simplyphoto/shared/pinned_mode.dart';

/// All libraries in the app. A tap shows the licenses of one (ABO-3).
class LicensesScreen extends StatefulWidget {
  /// Creates the list.
  const LicensesScreen({super.key});

  @override
  State<LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<LicensesScreen> {
  Future<Map<String, List<LicenseEntry>>>? _licenses;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _licenses ??= readLicenses(DefaultAssetBundle.of(context));
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(texts.allLicenses)),
      body: FutureBuilder(
        future: _licenses,
        builder: (context, snapshot) {
          if (snapshot.hasError) return MessageView(icon: Icons.error_outline, text: texts.licensesFailed);
          final all = snapshot.data?.entries.toList();
          if (all == null) return const Center(child: CircularProgressIndicator());
          return ListView.builder(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            itemCount: all.length,
            itemBuilder: (context, index) {
              final MapEntry(key: name, value: entries) = all[index];
              return ListTile(
                title: Text(name),
                onTap: () => unawaited(
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      settings: staysWhilePinned,
                      builder: (context) => _LicenseScreen(name: name, entries: entries),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _LicenseScreen extends StatelessWidget {
  const _LicenseScreen({required this.name, required this.entries});

  final String name;
  final List<LicenseEntry> entries;

  @override
  Widget build(BuildContext context) {
    final paragraphs = [
      for (final (index, entry) in entries.indexed) ...[if (index > 0) null, ...entry.paragraphs],
    ];
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: ListView.builder(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
        itemCount: paragraphs.length,
        itemBuilder: (context, index) => switch (paragraphs[index]) {
          null => const Divider(height: 32),
          LicenseParagraph(:final text, indent: LicenseParagraph.centeredIndent) => Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          LicenseParagraph(:final text, :final indent) => Padding(
            padding: EdgeInsetsDirectional.only(top: 8, start: 16.0 * indent),
            child: Text(text),
          ),
        },
      ),
    );
  }
}
