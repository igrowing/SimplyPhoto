import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simplyphoto/app/kept_padding.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

void main() {
  const bars = FakeViewPadding(top: 24, bottom: 48);

  Future<void> show(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..padding = bars;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: KeptPadding(
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PhotoToolbar(
                buttons: [ToolbarButton(label: 'More', icon: Icons.more_vert, onPressed: () {})],
              ),
            ),
          ),
        ),
      ),
    );
  }

  double height(WidgetTester tester) => tester.getSize(find.byType(PhotoToolbar, skipOffstage: false)).height;

  Future<void> hideBars(WidgetTester tester) async {
    tester.view.padding = FakeViewPadding.zero;
    await tester.pump();
  }

  testWidgets('GAL-39 the toolbar is lower when the navigation buttons hide, and higher when they come back', (
    tester,
  ) async {
    await show(tester);
    expect(height(tester), photoToolbarHeight + 48);
    await hideBars(tester);
    expect(height(tester), photoToolbarHeight);
    tester.view.padding = bars;
    await tester.pump();
    expect(height(tester), photoToolbarHeight + 48);
  });

  testWidgets('LOK-2, GAL-39 nothing jumps while the viewer hides the bars, nor until they are back', (tester) async {
    await show(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push(PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const SizedBox.expand())));
    await tester.pumpAndSettle();
    await hideBars(tester);
    expect(height(tester), photoToolbarHeight + 48);
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(height(tester), photoToolbarHeight + 48);
    // They stay hidden, as the phone always hides them.
    await tester.pump(KeptPadding.grace);
    await tester.pump();
    expect(height(tester), photoToolbarHeight);
  });
}
