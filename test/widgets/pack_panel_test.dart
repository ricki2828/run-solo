import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/pack_panel.dart';

Future<void> _pump(
  WidgetTester tester,
  Units units, {
  String stage = 'month3',
  VoidCallback? onShare,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: runSoloTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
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

Iterable<String> _texts(WidgetTester tester, {Finder? within}) => tester
    .widgetList<Text>(
      within == null
          ? find.byType(Text)
          : find.descendant(of: within, matching: find.byType(Text)),
    )
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');

void main() {
  testWidgets('km: paces read per km on card and band sheet', (tester) async {
    await _pump(tester, Units.km);
    expect(_texts(tester).any((s) => s.endsWith('/km')), isTrue);
    expect(_texts(tester).any((s) => s.contains('/mi')), isFalse);
    // Tap the standing card to open the age-band reference table sheet.
    await tester.tap(find.byKey(const ValueKey('pack-card')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pack-table')), findsOneWidget);
    expect(_texts(tester).any((s) => s.endsWith('/KM')), isTrue);
  });

  testWidgets('miles: pace axis, band table and distance sheet convert', (
    tester,
  ) async {
    await _pump(tester, Units.mi);
    final texts = _texts(tester).toList();
    expect(texts.any((s) => s.endsWith('/mi')), isTrue);
    expect(texts.any((s) => s.contains('/km') || s.contains('/KM')), isFalse);
    // The norm stays per-km internally: 6:18/km = 10:08/mi.
    expect(texts, contains('10:08/mi'));

    // Reference table sheet also converts to /MI.
    await tester.tap(find.byKey(const ValueKey('pack-card')));
    await tester.pumpAndSettle();
    expect(_texts(tester).any((s) => s.endsWith('/MI')), isTrue);
    Navigator.of(
      tester.element(find.byKey(const ValueKey('progress-pack-sheet'))),
    ).pop();
    await tester.pumpAndSettle();

    // Distance tap-to-sheet converts total and daily bars to miles.
    await tester.tap(find.byKey(const ValueKey('progress-distance-tile')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('distance-sheet-card'));
    final story = ProgressSnapshot.sample('month3').story!;
    final headline = tester
        .widget<Text>(
          find.descendant(
            of: sheet,
            matching: find.byKey(const ValueKey('pack-statement')),
          ),
        )
        .data!;
    expect(headline, contains(' MI IN '));
    expect(headline, isNot(contains(' KM ')));
    expect(headline, startsWith((story.km / 1.609344).toStringAsFixed(1)));
    final biggest = story.dailyKm.reduce((a, b) => a > b ? a : b);
    expect(
      _texts(tester, within: sheet),
      contains((biggest / 1.609344).toStringAsFixed(1)),
    );
  });

  testWidgets('distance sheet bars carry a km label per run day', (
    tester,
  ) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('progress-distance-tile')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('distance-sheet-card'));
    final story = ProgressSnapshot.sample('month3').story!;
    for (final km in story.dailyKm.where((k) => k > 0)) {
      expect(_texts(tester, within: sheet), contains(km.toStringAsFixed(1)));
    }
  });

  testWidgets('streak sheet consistency bars carry a per-week label', (
    tester,
  ) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('progress-streak-tile')));
    await tester.pumpAndSettle();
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

  Color cardColour(WidgetTester tester, Key key) {
    final card = tester.widget<Container>(find.byKey(key));
    return (card.decoration! as BoxDecoration).color!;
  }

  Iterable<Color> barFills(WidgetTester tester, Key key) => tester
      .widgetList<Container>(
        find.descendant(of: find.byKey(key), matching: find.byType(Container)),
      )
      .map((c) => c.decoration)
      .whereType<BoxDecoration>()
      .map((d) => d.color)
      .whereType<Color>();

  Iterable<Color> textColours(WidgetTester tester, Key key) => tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(key), matching: find.byType(Text)),
      )
      .map((t) => t.style?.color)
      .whereType<Color>();

  testWidgets('streak sheet: cobalt card, every drawn colour reads on it', (
    tester,
  ) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('progress-streak-tile')));
    await tester.pumpAndSettle();
    const sheetKey = ValueKey('streak-sheet-card');
    final field = cardColour(tester, sheetKey);
    expect(field, HeroColour.cobalt);
    for (final c in textColours(tester, sheetKey)) {
      expect(contrastRatio(c, field), greaterThanOrEqualTo(4.5), reason: '$c');
    }
    final bars = barFills(tester, sheetKey).where((c) => c != field).toList();
    for (final c in bars) {
      expect(
        contrastRatio(Color.alphaBlend(c, field), field),
        greaterThanOrEqualTo(3),
        reason: '$c',
      );
    }
    expect(bars.where((c) => c == HeroColour.lime).length, 1);
    expect(bars.where((c) => c == HeroColour.onField).length, greaterThan(1));
    expect(
      find.descendant(
        of: find.byKey(sheetKey),
        matching: find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter.runtimeType.toString() == '_DashedOutline',
        ),
      ),
      findsOneWidget,
    );
    final texts = _texts(tester, within: find.byKey(sheetKey)).toList();
    expect(texts.any((s) => s.contains('4 wks\nfreeze')), isTrue);
    expect(texts.any((s) => s.startsWith('White is a week')), isTrue);
    expect(
      texts.any((s) => s.contains('Lime is') || RegExp(r'\bice\b').hasMatch(s)),
      isFalse,
    );
  });

  testWidgets('distance sheet: teal card, lime longest day, zero days say 0', (
    tester,
  ) async {
    await _pump(tester, Units.km);
    await tester.tap(find.byKey(const ValueKey('progress-distance-tile')));
    await tester.pumpAndSettle();
    const sheetKey = ValueKey('distance-sheet-card');
    final field = cardColour(tester, sheetKey);
    expect(field, HeroColour.teal);
    for (final c in textColours(tester, sheetKey)) {
      expect(contrastRatio(c, field), greaterThanOrEqualTo(4.5), reason: '$c');
    }
    final bars = barFills(tester, sheetKey).where((c) => c != field).toList();
    for (final c in bars) {
      expect(
        contrastRatio(Color.alphaBlend(c, field), field),
        greaterThanOrEqualTo(3),
        reason: '$c',
      );
    }
    expect(bars.where((c) => c == HeroColour.lime).length, 1);
    final story = ProgressSnapshot.sample('month3').story!;
    final best = story.dailyKm.reduce((a, b) => a > b ? a : b);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('pack-longest-day'))).data,
      endsWith('${best.toStringAsFixed(1)} km.'),
    );
    final zeroDays = story.dailyKm.where((k) => k == 0).length;
    expect(
      find.descendant(of: find.byKey(sheetKey), matching: find.text('0')),
      findsNWidgets(zeroDays),
    );
    expect(find.byKey(const ValueKey('pack-ghost')), findsNothing);
  });

  group('large text', () {
    Future<void> pumpSheetAt(
      WidgetTester tester,
      double scale,
      Key tileKey,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, Units.km);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(tileKey));
      await tester.pump();
      await tester.tap(find.byKey(tileKey));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    double labelHeight(WidgetTester tester) {
      final labels = find.descendant(
        of: find.byKey(const ValueKey('pack-week-labels')),
        matching: find.byType(Text),
      );
      final hs = tester
          .widgetList<Text>(labels)
          .map((t) => tester.getSize(find.byWidget(t)).height)
          .toSet();
      expect(hs.length, 1, reason: 'every label the same height');
      return hs.single;
    }

    testWidgets('week labels do not grow with text size', (tester) async {
      const tile = ValueKey('progress-streak-tile');
      await pumpSheetAt(tester, 1.0, tile);
      final at1 = labelHeight(tester);
      await pumpSheetAt(tester, 1.3, tile);
      expect(labelHeight(tester), at1);
      await pumpSheetAt(tester, 2.0, tile);
      expect(labelHeight(tester), at1);
    });

    testWidgets('distance value labels fit their 16 dp slot at 2.0', (
      tester,
    ) async {
      await pumpSheetAt(tester, 2.0, const ValueKey('progress-distance-tile'));
      final story = ProgressSnapshot.sample('month3').story!;
      for (final km in story.dailyKm.where((k) => k > 0)) {
        final label = find.descendant(
          of: find.byKey(const ValueKey('distance-sheet-card')),
          matching: find.text(km.toStringAsFixed(1)),
        );
        expect(label, findsWidgets);
        expect(
          tester.getSize(label.first).height,
          lessThanOrEqualTo(16),
          reason: '$km',
        );
      }
    });
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('card and band sheet name the 5K and its run at ${scale}x', (
      tester,
    ) async {
      await _pump(tester, Units.km, textScale: scale);
      expect(_texts(tester), contains('M40-49 · 5K AGE NORMS'));
      expect(_texts(tester), contains('5K PACE · SLOWER → FASTER'));
      final src = find.byKey(const ValueKey('pack-source'));
      final line = (tester.widget<Text>(src).data)!;
      expect(line, startsWith('From your 5K · 19 Dec'));
      expect(line, contains('23:01 (21:44 true)'));
      expect(line, contains('4:21/km true'));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('pack-card')));
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('progress-pack-sheet'));
      expect(
        _texts(tester, within: sheet),
        containsAll(['M40-49 · 5K AGE NORMS', 'You, this week']),
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.byKey(const ValueKey('pack-source')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a standing without a source shows no provenance line', (
    tester,
  ) async {
    await _pump(tester, Units.km, stage: 'week2');
    expect(find.byKey(const ValueKey('pack-source')), findsNothing);
  });

  testWidgets('only easy runs: asks for a hard effort, not a profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final base = ProgressSnapshot.sample('week2');
    await tester.pumpWidget(
      MaterialApp(
        theme: runSoloTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PackPanel(
              snapshot: ProgressSnapshot(
                runCount: 3,
                level: base.level,
                streak: base.streak,
                firsts: base.firsts,
                needsHardEffort: true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(_texts(tester), contains('DO A HARD EFFORT TO SEE YOUR AGE NORMS'));
    expect(find.byKey(const ValueKey('pack-needs-hard')), findsOneWidget);
    expect(find.byKey(const ValueKey('pack-profile')), findsNothing);
  });
}
