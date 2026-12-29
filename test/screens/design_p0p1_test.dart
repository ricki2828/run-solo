import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/map/map_surface.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/inrun_moments.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/lanes.dart' show contrastRatio;
import 'package:run_solo/theme/pack_look.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/theme/zones.dart';
import 'package:run_solo/widgets/chrome.dart' show BottomNav;
import 'package:run_solo/widgets/inrun_moment.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import 'home_hero_support.dart';
import 'inrun_moment_test.dart' show eventSpec, gone, moment, openRun, step;

/// The 29-Dec-2026 design review, P0 and P1: what each fix must keep true.
void main() {
  void view(WidgetTester tester, double h, double scale) {
    tester.view.physicalSize = Size(1080, h * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  group('P0-1: the moment band never cuts a line in half', () {
    /// True when something above [e] paints it at no opacity, or not at all.
    bool hidden(Element e) {
      var out = false;
      e.visitAncestorElements((a) {
        final r = a.renderObject;
        final w = a.widget;
        if ((r is RenderAnimatedOpacity && r.opacity.value < 0.01) ||
            (w is Visibility && !w.visible)) {
          out = true;
        }
        return !out;
      });
      return out;
    }

    void expectClear(WidgetTester tester, InrunMomentKind kind, String why) {
      final band = tester.getRect(moment(kind));
      expect(band.height, greaterThan(80), reason: why);
      final overlay = find.byType(InrunMomentOverlay);
      var seen = 0;
      for (final e in find.byType(Text).evaluate()) {
        var own = false;
        e.visitAncestorElements((a) {
          own = a.widget is InrunMomentOverlay;
          return !own;
        });
        if (own || hidden(e)) continue;
        seen++;
        final box = e.renderObject! as RenderBox;
        final rect = MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
        // The ladder's digits run beside the band's right end by design.
        if (rect.left >= 360 - 24) continue;
        expect(
          rect.overlaps(band),
          isFalse,
          reason: '$why: "${(e.widget as Text).data}" $rect under $band',
        );
      }
      expect(overlay, findsOneWidget);
      // The heart rate and total time above it, PAUSE and STOP below it.
      expect(seen, greaterThan(4), reason: why);
    }

    for (final h in [640.0, 800.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('km mark, rep done, halfway at 360x$h x$scale', (
          tester,
        ) async {
          final why = '360x$h x$scale';
          // A structured session at 1.3 already overflows its page by 43 to
          // 48 dp on main (found 29-Dec, not this change's); only the band
          // is judged here.
          void knownOverflow() {
            if (scale == 1.0) return;
            final e = tester.takeException();
            expect(e == null || '$e'.contains('overflowed'), isTrue);
          }

          var fake = await openRun(tester);
          view(tester, h, scale);
          await tester.pump();
          await step(tester, fake, 340);
          await tester.pump(const Duration(milliseconds: 300));
          expectClear(tester, InrunMomentKind.distanceMark, 'free $why');
          await gone(tester);
          await tester.pump(const Duration(milliseconds: 200));
          // The numbers are back.
          final pace = find.text('CURRENT PACE').evaluate();
          expect(pace, isNotEmpty);
          expect(hidden(pace.first), isFalse);

          fake = await openRun(
            tester,
            mode: RecordMode.intervals,
            spec: fourByFourSpec(),
          );
          view(tester, h, scale);
          await fake.lap(LapSource.button);
          await tester.pump();
          await step(tester, fake, 240);
          await step(tester, fake, 1);
          await tester.pump(const Duration(milliseconds: 200));
          knownOverflow();
          expectClear(tester, InrunMomentKind.repDone, 'intervals $why');
          await gone(tester);

          fake = await openRun(
            tester,
            mode: RecordMode.intervals,
            spec: eventSpec(),
          );
          view(tester, h, scale);
          await tester.pump();
          await step(tester, fake, 800);
          await tester.pump(const Duration(milliseconds: 200));
          knownOverflow();
          expectClear(tester, InrunMomentKind.halfway, 'event $why');
          await gone(tester);
          knownOverflow();
        });
      }
    }
  });

  group('P1-4: PAUSE is the primary, STOP an outline', () {
    testWidgets('fill, size and distance', (tester) async {
      await openRun(tester);
      BoxDecoration face(String label) =>
          tester
                  .widgetList<Container>(
                    find.ancestor(
                      of: find.text(label),
                      matching: find.byType(Container),
                    ),
                  )
                  .firstWhere((c) => c.decoration is BoxDecoration)
                  .decoration!
              as BoxDecoration;
      Rect rect(String label) => tester.getRect(
        find
            .ancestor(of: find.text(label), matching: find.byType(Container))
            .first,
      );
      expect(face('PAUSE').color, isNotNull);
      expect(face('PAUSE').border, isNull);
      expect(face('STOP').color, isNull);
      expect(face('STOP').border, isNotNull);
      expect(rect('PAUSE').width, greaterThan(rect('STOP').width * 1.3));
      expect(rect('STOP').left - rect('PAUSE').right, Space.x24);
      expect(rect('STOP').height, greaterThanOrEqualTo(48));
    });

    test('both labels read on every flood', () {
      const types = [
        AuroraRunType.free,
        AuroraRunType.laps,
        AuroraRunType.goal,
        AuroraRunType.intervals,
        AuroraRunType.tests,
        AuroraRunType.trail,
      ];
      for (final f in [
        for (var z = 1; z <= HrZones.count; z++) RunFlood.of(z, types.first),
        for (final c in types) RunFlood.of(0, c),
      ]) {
        final t = f.tokens(RunSoloTokens.dark);
        expect(
          contrastRatio(t.bgBase, t.inkPrimary),
          greaterThanOrEqualTo(4.5),
          reason: 'PAUSE on ${f.background}',
        );
        expect(
          contrastRatio(t.inkPrimary, f.background),
          greaterThanOrEqualTo(4.5),
          reason: 'STOP on ${f.background}',
        );
      }
    });
  });

  group('P1-3: one colour field on Home', () {
    testWidgets('the last run and the pack are white cards', (tester) async {
      await pumpHome(tester, heroServices(reducedMotion: true));
      Color? fill(String key) =>
          (tester
                      .widget<Container>(
                        find.byKey(ValueKey(key), skipOffstage: false),
                      )
                      .decoration!
                  as BoxDecoration)
              .color;
      expect(fill('last-run-card'), Ledger.card);
      expect(fill('pack-hero'), Ledger.card);
    });

    test('teal, violet and the crowd bars read on white', () {
      expect(
        contrastRatio(HeroColour.teal, Ledger.card),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(PackLook.violet, Ledger.card),
        greaterThanOrEqualTo(4.5),
      );
      final crowd = Color.alphaBlend(PackLook.crowdOnCard, Ledger.card);
      expect(contrastRatio(crowd, Ledger.card), greaterThanOrEqualTo(3));
      expect(contrastRatio(PackLook.youBar, crowd), greaterThanOrEqualTo(3));
    });

    for (final scale in [1.0, 1.3, 1.6]) {
      testWidgets('P0-2: every last-run figure clears its card x$scale', (
        tester,
      ) async {
        await pumpHome(tester, heroServices(reducedMotion: true));
        view(tester, 800, scale);
        await pumpTimes(tester, 4);
        final card = find.byKey(const ValueKey('last-run-card'));
        await tester.ensureVisible(card);
        await tester.pump();
        final box = tester.getRect(card);
        final pace = find.descendant(
          of: card,
          matching: find.textContaining('/km'),
        );
        expect(pace, findsOneWidget);
        for (final e
            in find
                .descendant(of: card, matching: find.byType(Text))
                .evaluate()) {
          final r = e.renderObject! as RenderBox;
          final rect = r.localToGlobal(Offset.zero) & r.size;
          expect(
            box.deflate(Ledger.cardPad).inflate(0.5).expandToInclude(rect),
            box.deflate(Ledger.cardPad).inflate(0.5),
            reason: '"${(e.widget as Text).data}" $rect in $box',
          );
        }
        // Scrolled to its end, nothing sits under the tabs.
        expect(
          tester.getRect(pace).bottom,
          lessThan(tester.getRect(find.byType(BottomNav)).top),
        );
      });
    }
  });

  group('P1-5: run detail', () {
    final d1 = DateTime.utc(2026, 9, 10, 6);
    final d2 = DateTime.utc(2026, 9, 14, 6);

    Future<void> open(
      WidgetTester tester, {
      double scale = 1.3,
      MapSurfaceFactory maps = const FakeMapSurfaceFactory(),
    }) async {
      view(tester, 640, scale);
      final faster = fourByFourFile(n: 2, start: d2, workSecPerKm: 262);
      await pumpApp(
        tester,
        fakeServices(
          files: [
            fourByFourFile(n: 1, start: d1, workSecPerKm: 284),
            faster,
          ],
          maps: maps,
        ),
        home: RunDetailScreen(runId: faster.id),
      );
      view(tester, 640, scale);
      await pumpTimes(tester, 6);
    }

    testWidgets('time, distance and heart rate share one size', (tester) async {
      await open(tester);
      double size(String label) => tester
          .widget<Text>(find.byKey(ValueKey('detail-figure-$label')))
          .textSpan!
          .style!
          .fontSize!;
      expect(size('distance'), size('time'));
      expect(size('avg hr'), size('time'));
      expect(size('time'), greaterThanOrEqualTo(28));
      // The unit is still said, as a small suffix.
      final span = tester
          .widget<Text>(find.byKey(const ValueKey('detail-figure-distance')))
          .textSpan!;
      expect(span.toPlainText(), matches(RegExp(r'^\d+\.\d\d km$')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the readout clears the bars, before and after a tap', (
      tester,
    ) async {
      await open(tester);
      final readout = find.byKey(const ValueKey('rep-readout'));
      final area = find.byKey(const ValueKey('rep-chart-area'));
      await tester.scrollUntilVisible(area, 200);
      await tester.ensureVisible(area);
      await tester.pump();
      double gap() => tester.getRect(area).top - tester.getRect(readout).bottom;
      expect(gap(), greaterThanOrEqualTo(Space.x8));
      final top = tester.getRect(area).top;
      await tester.tapAt(tester.getRect(area).topLeft + const Offset(20, 8));
      await tester.pump();
      expect(find.textContaining('bpm'), findsWidgets);
      expect(gap(), greaterThanOrEqualTo(Space.x8));
      expect(tester.getRect(area).top, top, reason: 'the bars do not move');
    });

    testWidgets('a flat stand-in is a low strip; a real map keeps 4:3', (
      tester,
    ) async {
      final frame = find.byKey(const ValueKey('map-card-0'));
      await open(tester);
      expect(tester.getSize(frame).height, 88);
      await open(tester, maps: const FakeMapSurfaceFactory(available: true));
      final real = tester.getSize(frame);
      expect(real.height, closeTo(real.width * 3 / 4, 0.5));
    });
  });

  test('S1: the live floods are the shared ramp', () {
    expect(HrZones.backgrounds.skip(1), const [
      Color(0xFF2F6DB5),
      Color(0xFF2E9E5B),
      Color(0xFFBE8500),
      Color(0xFFE86A1C),
      Color(0xFFD6283B),
    ]);
    expect(HrZones.backgrounds.skip(1), HrZones.distributionLight.skip(1));
    final max = RunFlood.of(5, AuroraRunType.free);
    expect(max.primary, const Color(0xFFFFFFFF));
    expect(max.secondary, const Color(0xFFFFFFFF));
  });
}
