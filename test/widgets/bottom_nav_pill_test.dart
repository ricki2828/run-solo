import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/supreme.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/chrome.dart';

import '../helpers.dart';

/// The pill under the current bottom-nav tab slides to the one tapped.
void main() {
  Future<void> open(WidgetTester tester, {ThemeData? theme}) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: theme == null ? _Nav() : Theme(data: theme, child: _Nav()),
    );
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
      tester.getCenter(find.text(label)).dx;

  testWidgets('nav pill starts under the current tab', (tester) async {
    await open(tester);
    expect(pillX(tester), closeTo(tabX(tester, 'Today'), 1));
  });

  testWidgets('nav pill slides to the tapped tab over 220 ms', (tester) async {
    await open(tester);
    final from = pillX(tester);
    await tester.tap(find.text('Progress'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final mid = pillX(tester);
    final to = tabX(tester, 'Progress');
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
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(pillX(tester), closeTo(tabX(tester, 'Settings'), 0.5));
  });

  double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  Finder pill() => find.descendant(
    of: find.byKey(const ValueKey('nav-pill')),
    matching: find.byType(DecoratedBox),
  );

  final themes = {
    'shipped light': ledgerTheme(runSoloTheme()),
    'dark tokens': runSoloTheme(brightness: Brightness.dark),
  };

  for (final theme in themes.entries) {
    testWidgets('grey pill, and the picked tab reads on it: ${theme.key}', (
      tester,
    ) async {
      await open(tester, theme: theme.value);
      final t = theme.value.extension<RunSoloTokens>()!;
      final box =
          tester.widget<DecoratedBox>(pill()).decoration as BoxDecoration;
      // The shared bar: a quiet grey pill, no ring, no blue.
      expect(box.color, t.bgSunken);
      expect(box.border, isNull);
      expect(contrast(SupremePalette.run, box.color!), greaterThanOrEqualTo(3));
      expect(contrast(t.inkPrimary, box.color!), greaterThanOrEqualTo(4.5));
      expect(contrast(t.inkMuted, t.bgRaised), greaterThanOrEqualTo(4.5));
      // The pill is faint, so the picked tab is also darker and bolder.
      final on = tester.widget<Text>(find.text('Today')).style!;
      final off = tester.widget<Text>(find.text('History')).style!;
      expect(on.fontWeight, FontWeight.w700);
      expect(off.fontWeight, FontWeight.w600);
      expect(on.color, t.inkPrimary);
      expect(off.color, t.inkMuted);
    });
  }

  for (final width in <double>[320, 360]) {
    for (final scale in <double>[1.0, 1.3, 2.0]) {
      testWidgets('nav labels sit inside the pill: $width dp x$scale', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester);
        tester.view.physicalSize =
            Size(width, 800) * tester.view.devicePixelRatio;
        await pumpTimes(tester, 3);
        for (final label in ['Today', 'History', 'Progress', 'Settings']) {
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final outer = tester.getRect(pill()).deflate(1.9);
          final text = tester.getRect(find.text(label));
          expect(text.left, greaterThanOrEqualTo(outer.left), reason: label);
          expect(text.right, lessThanOrEqualTo(outer.right), reason: label);
          // One size on all four tabs, and never small.
          final sizes = {
            for (final l in ['Today', 'History', 'Progress', 'Settings'])
              tester.widget<Text>(find.text(l)).textScaler!.scale(13),
          };
          expect(sizes, hasLength(1), reason: label);
          expect(sizes.single, greaterThanOrEqualTo(12), reason: label);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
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
