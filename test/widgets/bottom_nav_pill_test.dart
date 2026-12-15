import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/widgets/chrome.dart';

import '../helpers.dart';

/// The pill under the current bottom-nav tab slides to the one tapped.
void main() {
  Future<void> open(WidgetTester tester) async {
    await pumpApp(tester, fakeServices(), home: _Nav());
    await pumpTimes(tester, 3);
  }

  double pillX(WidgetTester tester) => tester
      .getCenter(
        find.descendant(
          of: find.byKey(const ValueKey('nav-pill')),
          matching: find.byType(DecoratedBox),
        ),
      )
      .dx;

  double tabX(WidgetTester tester, String label) =>
      tester.getCenter(find.bySemanticsLabel(label)).dx;

  testWidgets('nav pill starts under the current tab', (tester) async {
    await open(tester);
    expect(pillX(tester), closeTo(tabX(tester, 'HOME'), 1));
  });

  testWidgets('nav pill slides to the tapped tab over 220 ms', (tester) async {
    await open(tester);
    final from = pillX(tester);
    await tester.tap(find.bySemanticsLabel('PROGRESS'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final mid = pillX(tester);
    final to = tabX(tester, 'PROGRESS');
    expect(mid, greaterThan(from + 1), reason: 'on its way');
    expect(mid, lessThan(to - 1), reason: 'not there yet');
    await tester.pump(const Duration(milliseconds: 160));
    expect(pillX(tester), closeTo(to, 0.5), reason: 'lands, no overshoot');
  });

  testWidgets('nav pill: reduced motion lands at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    await tester.tap(find.bySemanticsLabel('SETTINGS'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(pillX(tester), closeTo(tabX(tester, 'SETTINGS'), 0.5));
  });
}

class _Nav extends StatefulWidget {
  @override
  State<_Nav> createState() => _NavState();
}

class _NavState extends State<_Nav> {
  AppTab tab = AppTab.home;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: const SizedBox.expand(),
    bottomNavigationBar: BottomNav(
      current: tab,
      onSelect: (t) => setState(() => tab = t),
    ),
  );
}
