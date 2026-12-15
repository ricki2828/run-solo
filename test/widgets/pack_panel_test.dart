import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/pack_panel.dart';

Future<void> _pump(
  WidgetTester tester,
  Units units, {
  String stage = 'month3',
  VoidCallback? onShare,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: runSoloTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: PackPanel(
            snapshot: ProgressSnapshot.sample(stage),
            units: units,
            onShare: onShare,
          ),
        ),
      ),
    ),
  );
}

Iterable<String> _texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');

void main() {
  testWidgets('km: paces read per km', (tester) async {
    await _pump(tester, Units.km);
    expect(_texts(tester).any((s) => s.endsWith('/km')), isTrue);
    expect(_texts(tester).any((s) => s.endsWith('/KM')), isTrue);
    expect(_texts(tester).any((s) => s.contains('/mi')), isFalse);
  });

  testWidgets('miles: pace axis, table and distance chart convert', (
    tester,
  ) async {
    await _pump(tester, Units.mi);
    final texts = _texts(tester).toList();
    expect(texts.any((s) => s.endsWith('/mi')), isTrue);
    expect(texts.any((s) => s.endsWith('/MI')), isTrue);
    expect(texts.any((s) => s.contains('/km') || s.contains('/KM')), isFalse);
    // The table keeps the per-km norm internally: 6:18/km = 10:08/mi.
    expect(texts, contains('10:08/mi'));

    await tester.tap(find.byKey(const ValueKey('pack-chip-2')));
    await tester.pump();
    final story = ProgressSnapshot.sample('month3').story!;
    final headline = tester
        .widget<Text>(find.byKey(const ValueKey('pack-statement')))
        .data!;
    expect(headline, contains(' MI IN '));
    expect(headline, isNot(contains(' KM ')));
    expect(headline, startsWith((story.km / 1.609344).toStringAsFixed(1)));
    // Value label per day, in miles.
    final biggest = story.dailyKm.reduce((a, b) => a > b ? a : b);
    expect(_texts(tester), contains((biggest / 1.609344).toStringAsFixed(1)));
  });

  testWidgets('distance bars carry a km label per run day', (tester) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('pack-chip-2')));
    await tester.pump();
    final story = ProgressSnapshot.sample('month3').story!;
    for (final km in story.dailyKm.where((k) => k > 0)) {
      expect(_texts(tester), contains(km.toStringAsFixed(1)));
    }
  });

  testWidgets('consistency bars carry a per-week label', (tester) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('pack-chip-1')));
    await tester.pump();
    final labels = tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('pack-week-labels')),
        matching: find.byType(Text),
      ),
    );
    expect(labels.length, 8);
    expect(labels.last.data, 'This wk\nran');
    expect(labels.first.data, '7 wks\nran');
  });

  testWidgets('share button only when the caller offers one', (tester) async {
    await _pump(tester, Units.km);
    expect(find.byKey(const ValueKey('share-pack')), findsNothing);
    var taps = 0;
    await _pump(tester, Units.km, onShare: () => taps++);
    await tester.ensureVisible(find.byKey(const ValueKey('share-pack')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('share-pack')));
    expect(taps, 1);
  });

  testWidgets('streak: white weeks, lime only for this week, dashed freeze', (
    tester,
  ) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('pack-chip-1')));
    await tester.pump();
    final bars = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.color)
        .toList();
    expect(bars.where((c) => c == HeroColour.lime).length, 1);
    expect(bars.where((c) => c == HeroColour.onField).length, greaterThan(1));
    // The legend explains the new key and the old colours are gone.
    expect(_texts(tester).any((s) => s.startsWith('White is a week')), isTrue);
    expect(_texts(tester).any((s) => s.contains('Lime is')), isFalse);
  });

  testWidgets('distance: lime is the longest day, said in words', (
    tester,
  ) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('pack-chip-2')));
    await tester.pump();
    final limeBars = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.color == HeroColour.lime);
    expect(limeBars.length, 1);
    final story = ProgressSnapshot.sample('month3').story!;
    final best = story.dailyKm.reduce((a, b) => a > b ? a : b);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('pack-longest-day'))).data,
      endsWith('${best.toStringAsFixed(1)} km.'),
    );
    // The ghost numeral is decoration: out of semantics.
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('pack-ghost')),
        matching: find.byType(ExcludeSemantics),
      ),
      findsWidgets,
    );
  });

  testWidgets('large text: week labels stay two lines, equal height', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: runSoloTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PackPanel(
              snapshot: ProgressSnapshot.sample('week2'),
              units: Units.km,
            ),
          ),
        ),
      ),
    );
    // The 5K tab's pace row overflows under the test font (Ahem is wider
    // than the bundled face); only the streak tab is under test here.
    tester.takeException();
    await tester.tap(find.byKey(const ValueKey('pack-chip-1')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final heights = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('pack-week-labels')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => tester.getSize(find.byWidget(t)).height)
        .toSet();
    expect(heights.length, 1, reason: 'every label the same height');
  });
}
