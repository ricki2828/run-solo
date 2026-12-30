import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/theme/supreme.dart';
import 'package:run_solo/widgets/chrome.dart';
import 'package:supreme_kit/supreme_kit.dart';

import '../helpers.dart';
import '../screens/settings_support.dart';

/// The shared Lanes kit in the app: the tab icons and the hidden gallery.
void main() {
  List<LaneIcon> icons(WidgetTester tester) => tester
      .widgetList<LaneIcon>(
        find.descendant(
          of: find.byType(BottomNav),
          matching: find.byType(LaneIcon),
        ),
      )
      .toList();

  testWidgets('the tab just chosen runs one lap, the others are still', (
    tester,
  ) async {
    var tab = AppTab.home;
    await pumpApp(
      tester,
      fakeServices(),
      home: StatefulBuilder(
        builder: (context, set) => Scaffold(
          bottomNavigationBar: BottomNav(
            current: tab,
            onSelect: (t) => set(() => tab = t),
          ),
        ),
      ),
    );
    await pumpTimes(tester, 3);
    expect(icons(tester).map((i) => i.icon), [
      LaneIcons.home,
      LaneIcons.history,
      LaneIcons.progress,
      LaneIcons.settings,
    ]);
    expect(icons(tester).map((i) => i.on), [true, false, false, false]);
    expect(icons(tester).map((i) => i.lap), everyElement(1));
    expect(icons(tester).first.accent, SupremePalette.run);

    await tester.tap(find.text('Progress'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final mid = icons(tester);
    expect(mid.map((i) => i.on), [false, false, true, false]);
    expect(mid[2].lap, inExclusiveRange(0, 1));
    expect([mid[0].lap, mid[1].lap, mid[3].lap], everyElement(1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(icons(tester)[2].lap, 1);
  });

  testWidgets('Settings opens the kit gallery, and it closes', (tester) async {
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 4);
    await openFrom(tester, find.byKey(const ValueKey('kit-gallery-row')));
    expect(find.byType(LaneKitGallery), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Close'));
    await settleAnimations(tester);
    expect(find.byType(LaneKitGallery), findsNothing);
  });
}
