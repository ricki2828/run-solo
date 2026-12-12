import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/theme/visual_look.dart';
import 'package:run_solo/theme/zones.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import '../helpers.dart';

/// The shared visual kit (packages/supreme_visuals) in Run's look: the
/// seven visuals over three sheets, each at rest (360x800, 360x640, text
/// 1.3), sparse (first day: nothing to draw yet) at the same three, and
/// mid-moment. Reduced motion must draw the resting frame exactly, so its
/// test matches the rest golden. Synthetic figures only.
void main() {
  Future<void> golden(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from CI',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  Future<void> pumpSheet(
    WidgetTester tester,
    int sheet, {
    required bool sparse,
    double? t = 1,
    VisualBeat beat = VisualBeat.calm,
    int height = 800,
    double scale = 1,
    bool reduced = false,
  }) async {
    await loadRunSoloFonts();
    tester.view.physicalSize = Size(1080, height * 3.0);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ledgerTheme(runSoloTheme()),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: _Sheet(sheet: sheet, sparse: sparse, t: t, beat: beat),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1.0 ? '' : '_text13';
    testWidgets('visual kit: lane labels on the rail$suffix', (tester) async {
      await loadRunSoloFonts();
      tester.view.physicalSize = const Size(1080, 800 * 3.0);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ledgerTheme(runSoloTheme()),
          home: const _SpreadLanes(),
        ),
      );
      await tester.pump();
      // Spread out, the labels fit on the rail: no key under it.
      expect(find.text('SPEED 12'), findsNothing);
      await golden(tester, 'visual_kit_lanes_spread_360x800$suffix');
    });
  }

  for (final sheet in [1, 2, 3]) {
    for (final sparse in [false, true]) {
      final state = sparse ? 'sparse' : 'rest';
      for (final (height, scale) in [(800, 1.0), (640, 1.0), (800, 1.3)]) {
        final suffix = scale == 1.0 ? '' : '_text13';
        final name = 'visual_kit_${sheet}_${state}_360x$height$suffix';
        testWidgets('visual kit: sheet $sheet, $state, 360x$height$suffix', (
          tester,
        ) async {
          await pumpSheet(
            tester,
            sheet,
            sparse: sparse,
            height: height,
            scale: scale,
          );
          await golden(tester, name);
        });
      }
    }

    testWidgets('visual kit: sheet $sheet, mid-moment', (tester) async {
      await pumpSheet(
        tester,
        sheet,
        sparse: false,
        // Truly mid-move: the moment ease is fast out (momentCurve(0.5) is
        // ~0.97, nearly the rest frame), so pin an early frame.
        t: 0.12,
        beat: VisualBeat.moment,
      );
      await golden(tester, 'visual_kit_${sheet}_moment_t12_360x800');
    });

    testWidgets('visual kit: sheet $sheet, reduced motion is the rest frame', (
      tester,
    ) async {
      // Playing (no pinned frame), as a moment, with animations off: the
      // very first frame must already be the resting one.
      await pumpSheet(
        tester,
        sheet,
        sparse: false,
        t: null,
        beat: VisualBeat.moment,
        reduced: true,
      );
      await golden(tester, 'visual_kit_${sheet}_rest_360x800');
    });
  }
}

/// Lanes far enough apart that each label sits on the rail (over or under
/// its dot), on a card and on the hero tile (Run's two looks).
class _SpreadLanes extends StatelessWidget {
  const _SpreadLanes();

  @override
  Widget build(BuildContext context) {
    final tok = Theme.of(context).extension<RunSoloTokens>()!;
    Widget strip(VisualLook look) => PackLaneStrip.lanes(
      marks: [
        for (final (l, v) in [
          (engine.IdentityLane.speed, 12.0),
          (engine.IdentityLane.aerobic, 38.0),
          (engine.IdentityLane.long, 64.0),
          (engine.IdentityLane.mid, 91.0),
        ])
          LaneMark(
            value: v,
            color: tok.laneFill(l),
            label: '${l.name.toUpperCase()} ${v.round()}',
          ),
      ],
      t: 1,
      look: look,
    );
    return Scaffold(
      backgroundColor: Ledger.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Card(
                title: '6 · LANE STRIP · SPREAD',
                child: strip(RunVisualLook.card),
              ),
              const SizedBox(height: 12),
              _Card(
                title: '6 · LANE STRIP · HERO LOOK',
                hero: true,
                child: strip(RunVisualLook.hero),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.sheet,
    required this.sparse,
    required this.t,
    required this.beat,
  });

  final int sheet;
  final bool sparse;
  final double? t;
  final VisualBeat beat;

  @override
  Widget build(BuildContext context) {
    final tok = Theme.of(context).extension<RunSoloTokens>()!;
    final look = RunVisualLook.card;
    final cards = switch (sheet) {
      1 => _sheet1(look, tok),
      2 => _sheet2(look, tok),
      _ => _sheet3(look, tok),
    };
    return Scaffold(
      backgroundColor: Ledger.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (title, child) in cards) ...[
                _Card(title: title, child: child),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<(String, Widget)> _sheet1(VisualLook look, RunSoloTokens tok) => [
    (
      '1 · USUAL-LINE COLUMNS · LAST 7 DAYS',
      UsualLineColumns(
        values: sparse
            ? const [0, 0, 0, 0, 0, 0, 0]
            : const [6.2, 0, 11.8, 0, 5.4, 0, 5.8],
        usual: sparse ? null : 3.7,
        usualLabel: 'USUAL 3.7/DAY',
        highlight: 6,
        colors: sparse
            ? null
            : [
                tok.typeFree,
                null,
                tok.typeGoal,
                null,
                tok.typeIntervals,
                null,
                null,
              ],
        labels: const ['F', 'S', 'S', 'M', 'T', 'W', 'T'],
        beat: beat,
        t: t,
        look: look,
      ),
    ),
    (
      '1 · USUAL-LINE COLUMNS · 5 WEEKS',
      UsualLineColumns(
        values: sparse
            ? const [0, 0, 0, 0, 0]
            : const [281, 296, 312, 330, 342],
        usual: sparse ? null : 305,
        usualLabel: 'USUAL 305',
        highlight: 4,
        beat: beat,
        t: t,
        look: look,
      ),
    ),
    (
      '2 · EFFORT BELT · ZONES',
      EffortBelt(
        weights: sparse ? const [0, 0, 0, 0, 0] : const [14, 38, 22, 11, 3],
        colors: [
          for (var z = 1; z <= 5; z++)
            HrZones.distribution(z, Brightness.light),
        ],
        marker: sparse ? null : 0.62,
        markerLabel: 'USUAL 60',
        beat: beat,
        t: t,
        look: look,
      ),
    ),
    (
      '2 · EFFORT BELT · PACE THIRDS',
      EffortBelt(
        weights: sparse ? const [0, 0, 0] : const [5, 4, 2],
        colors: [tok.semFaster, tok.semWarn, tok.semSlower],
        beat: beat,
        t: t,
        look: look,
      ),
    ),
  ];

  List<(String, Widget)> _sheet2(VisualLook look, RunSoloTokens tok) {
    // A loop with a bulge: shape only, no place.
    final loop = [
      for (var i = 0; i <= 48; i++)
        Offset(
          math.sin(i / 48 * 2 * math.pi) *
              (1 + 0.3 * math.sin(i / 48 * 6 * math.pi)),
          -math.cos(i / 48 * 2 * math.pi) * 0.8,
        ),
    ];
    final quiet = look.rail;
    final skyline = [
      SkylineBlock(width: 600, level: 0.3, color: tok.structureOpen),
      for (var i = 0; i < 8; i++) ...[
        SkylineBlock(width: 100, level: 1, color: look.ink),
        if (i < 7) SkylineBlock(width: 70, level: 0.3, color: quiet),
      ],
      SkylineBlock(width: 300, level: 0.3, color: tok.structureOpen),
    ];
    return [
      (
        '3 · TRACE STAMP · ROUTE',
        TraceStamp.route(
          points: sparse ? const [] : loop,
          color: tok.typeFree,
          beat: beat,
          t: t,
          look: look,
        ),
      ),
      (
        '3 · TRACE STAMP · 8 × 400 m',
        TraceStamp.skyline(
          blocks: sparse ? const [] : skyline,
          beat: beat,
          t: t,
          look: look,
        ),
      ),
      (
        '4 · USUAL-BAND RANGE',
        UsualBandRange(
          value: 47.2,
          low: sparse ? null : 44,
          high: sparse ? null : 48.5,
          min: 35,
          max: 60,
          building: 'BUILDING USUAL · 2/7',
          beat: beat,
          t: t,
          look: look,
        ),
      ),
    ];
  }

  List<(String, Widget)> _sheet3(VisualLook look, RunSoloTokens tok) {
    final bell = packSilhouette(16);
    return [
      (
        '5 · DUEL BAR · 5K',
        DuelBar(
          now: 1383,
          nowLabel: 'NOW',
          nowText: '23:03',
          then: sparse ? null : 1421,
          thenLabel: '6 WK AGO',
          thenText: '23:41',
          lowerIsBetter: true,
          baselineLabel: 'BASELINE SET',
          beat: beat,
          t: t,
          look: look,
        ),
      ),
      (
        '6 · PACK STRIP',
        PackLaneStrip.pack(
          bars: bell,
          you: sparse ? null : 9,
          barColor: tok.typeTests.withValues(alpha: 0.45),
          caption: sparse ? 'CALIBRATING' : null,
          beat: beat,
          t: t,
          look: look,
        ),
      ),
      (
        '6 · LANE STRIP',
        PackLaneStrip.lanes(
          marks: sparse
              ? const []
              : [
                  for (final (l, v) in [
                    (engine.IdentityLane.speed, 60.0),
                    (engine.IdentityLane.aerobic, 72.0),
                    (engine.IdentityLane.long, 79.0),
                    (engine.IdentityLane.mid, 85.0),
                  ])
                    LaneMark(
                      value: v,
                      color: tok.laneFill(l),
                      label: '${l.name.toUpperCase()} ${v.round()}',
                    ),
                ],
          caption: sparse ? 'RUN A 5K TO PLACE YOUR LANES' : null,
          beat: beat,
          t: t,
          look: look,
        ),
      ),
      (
        '7 · DELTA CHIP · EVIDENCE METER',
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (sparse)
              DeltaChip(text: 'Week 1', look: look)
            else ...[
              DeltaChip(
                text: '${signed('12%', 12)} vs usual',
                tone: deltaTone(12),
                look: look,
              ),
              DeltaChip(
                text: signed('0:38', -38),
                tone: deltaTone(-38, lowerIsBetter: true),
                look: look,
              ),
              DeltaChip(
                text: '${signed('4%', 4)} pace',
                tone: deltaTone(4, lowerIsBetter: true),
                look: look,
              ),
            ],
            EvidenceMeter(
              filled: sparse ? 0 : 3,
              of: 4,
              beat: beat,
              t: t,
              look: look,
            ),
          ],
        ),
      ),
    ];
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child, this.hero = false});
  final String title;
  final Widget child;

  /// On the hero tile, in the hero look.
  final bool hero;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: hero ? Ledger.hero : Ledger.card,
      borderRadius: BorderRadius.circular(Ledger.radiusCard),
      border: Border.all(color: Ledger.divider),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: (hero ? RunVisualLook.hero : RunVisualLook.card).label,
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}
