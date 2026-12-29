import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

/// The visuals as widgets: what a screen reader hears, when they repaint,
/// their timing, and bad data. Synthetic figures only.
void main() {
  final look = VisualLook.fallback(ThemeData());

  Widget host(Widget child, {bool still = false, double width = 360}) =>
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      );

  group('semantics', () {
    testWidgets('no label: the figures and words beside a visual are read', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          Column(
            children: [
              DuelBar(
                now: 1383,
                nowLabel: 'NOW',
                nowText: '23:03',
                then: 1421,
                thenLabel: '6 WK AGO',
                thenText: '23:41',
                t: 1,
                look: look,
              ),
              PackLaneStrip.pack(
                bars: const [],
                you: null,
                barColor: look.rail,
                caption: 'CALIBRATING',
                t: 1,
                look: look,
              ),
              UsualLineColumns(
                values: const [1, 2],
                labels: const ['M', 'T'],
                t: 1,
                look: look,
              ),
            ],
          ),
        ),
      );
      for (final text in ['NOW', '23:03', '6 WK AGO', '23:41', 'CALIBRATING']) {
        expect(find.bySemanticsLabel(text), findsOneWidget, reason: text);
      }
      expect(find.bySemanticsLabel('M'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a label is the one reading: the parts are not read again', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          DuelBar(
            now: 1383,
            nowLabel: 'NOW',
            nowText: '23:03',
            t: 1,
            look: look,
            semanticLabel: '5K now 23:03',
          ),
        ),
      );
      expect(find.bySemanticsLabel('5K now 23:03'), findsOneWidget);
      expect(find.bySemanticsLabel('23:03'), findsNothing);
      handle.dispose();
    });
  });

  group('painted words', () {
    const lanes = [
      LaneMark(value: 12, color: Color(0xFFEE2288), label: 'SPEED 12'),
      LaneMark(value: 38, color: Color(0xFF22AA22), label: 'AEROBIC 38'),
      LaneMark(value: 64, color: Color(0xFF2288CC), label: 'LONG 64'),
      LaneMark(value: 91, color: Color(0xFF8866EE), label: 'MID 91'),
    ];
    const read = 'SPEED 12, AEROBIC 38, LONG 64, MID 91';

    testWidgets('no label: words drawn on the canvas are read', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          Column(
            children: [
              PackLaneStrip.lanes(marks: lanes, t: 1, look: look),
              PackLaneStrip.pack(
                bars: const [1, 2, 1],
                you: 1,
                barColor: look.rail,
                t: 1,
                look: look,
              ),
              UsualLineColumns(
                values: const [1, 2],
                usual: 1.5,
                usualLabel: 'USUAL 1.5',
                t: 1,
                look: look,
              ),
              EffortBelt(
                weights: const [1, 1],
                colors: const [Color(0xFF00AA00), Color(0xFF0000AA)],
                marker: 0.4,
                markerLabel: 'USUAL 60',
                t: 1,
                look: look,
              ),
            ],
          ),
          // Wide enough for every lane label to sit on the rail.
          width: 600,
        ),
      );
      for (final words in [read, 'YOU', 'USUAL 1.5', 'USUAL 60']) {
        expect(find.bySemanticsLabel(words), findsOneWidget, reason: words);
      }
      handle.dispose();
    });

    testWidgets('a label of its own: the drawn words are not read twice', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          PackLaneStrip.lanes(
            marks: lanes,
            t: 1,
            look: look,
            semanticLabel: 'Lanes: mid strongest',
          ),
        ),
      );
      expect(find.bySemanticsLabel('Lanes: mid strongest'), findsOneWidget);
      expect(find.bySemanticsLabel(read), findsNothing);
      handle.dispose();
    });

    testWidgets('each dot in the lane key is ringed in the surface colour', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(PackLaneStrip.lanes(marks: lanes, t: 1, look: look), width: 160),
      );
      final dots = tester.widgetList<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('lane-key')),
          matching: find.byType(Container),
        ),
      );
      expect(dots, hasLength(lanes.length));
      for (final d in dots) {
        final border = (d.decoration! as BoxDecoration).border! as Border;
        expect(border.top.color, look.surface);
        expect(border.top.width, 2);
      }
    });

    testWidgets('no YOU on a pack with no real bars or a bar not there', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      for (final (bars, you) in [
        (const [double.nan, double.nan], 0),
        (const [1.0, 2.0], 5),
      ]) {
        await tester.pumpWidget(
          host(
            PackLaneStrip.pack(
              bars: bars,
              you: you,
              barColor: look.rail,
              t: 1,
              look: look,
            ),
          ),
        );
        expect(find.bySemanticsLabel('YOU'), findsNothing);
      }
      handle.dispose();
    });
  });

  group('repaint', () {
    CustomPainter painterOf(WidgetTester tester, Type visual) => tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byType(visual),
            matching: find.byType(CustomPaint),
          ),
        )
        .firstWhere((p) => p.painter != null)
        .painter!;

    Future<bool> repaints(
      WidgetTester tester,
      Type visual,
      Widget a,
      Widget b,
    ) async {
      await tester.pumpWidget(host(a));
      final first = painterOf(tester, visual);
      await tester.pumpWidget(host(b));
      return painterOf(tester, visual).shouldRepaint(first);
    }

    test('a look equals its copy', () {
      expect(VisualLook.fallback(ThemeData()), look);
      expect(look.copyWith().hashCode, look.hashCode);
      expect(look.copyWith(ink: const Color(0xFF123456)), isNot(look));
    });

    testWidgets('belt: colours, marker label and thickness repaint', (
      tester,
    ) async {
      EffortBelt belt({
        Color c = const Color(0xFF00AA00),
        String label = 'USUAL',
        double thick = 12,
      }) => EffortBelt(
        weights: [1, 2],
        colors: [c, const Color(0xFF0000AA)],
        marker: 0.5,
        markerLabel: label,
        thickness: thick,
        t: 1,
        look: look,
      );
      expect(await repaints(tester, EffortBelt, belt(), belt()), isFalse);
      expect(
        await repaints(
          tester,
          EffortBelt,
          belt(),
          belt(c: const Color(0xFFAA0000)),
        ),
        isTrue,
      );
      expect(
        await repaints(tester, EffortBelt, belt(), belt(label: 'USUAL 60')),
        isTrue,
      );
      expect(
        await repaints(tester, EffortBelt, belt(), belt(thick: 16)),
        isTrue,
      );
    });

    testWidgets('band: its scale repaints', (tester) async {
      UsualBandRange band(double max) => UsualBandRange(
        value: 50,
        low: 40,
        high: 60,
        min: 0,
        max: max,
        t: 1,
        look: look,
      );
      expect(
        await repaints(tester, UsualBandRange, band(100), band(100)),
        isFalse,
      );
      expect(
        await repaints(tester, UsualBandRange, band(100), band(200)),
        isTrue,
      );
    });

    testWidgets('columns: colours and the usual label repaint', (tester) async {
      UsualLineColumns cols({
        Color c = const Color(0xFF00AA00),
        String label = 'USUAL',
      }) => UsualLineColumns(
        values: [1, 2],
        usual: 1.5,
        usualLabel: label,
        colors: [c, null],
        t: 1,
        look: look,
      );
      expect(await repaints(tester, UsualLineColumns, cols(), cols()), isFalse);
      expect(
        await repaints(
          tester,
          UsualLineColumns,
          cols(),
          cols(c: const Color(0xFFAA0000)),
        ),
        isTrue,
      );
      expect(
        await repaints(tester, UsualLineColumns, cols(), cols(label: 'U 2')),
        isTrue,
      );
    });

    testWidgets('pack: bar colour and the YOU tag repaint', (tester) async {
      PackLaneStrip pack({
        Color c = const Color(0xFF00AA00),
        String you = 'YOU',
      }) => PackLaneStrip.pack(
        bars: [1, 2, 1],
        you: 1,
        barColor: c,
        youLabel: you,
        t: 1,
        look: look,
      );
      expect(await repaints(tester, PackLaneStrip, pack(), pack()), isFalse);
      expect(
        await repaints(
          tester,
          PackLaneStrip,
          pack(),
          pack(c: const Color(0xFFAA0000)),
        ),
        isTrue,
      );
      expect(
        await repaints(tester, PackLaneStrip, pack(), pack(you: 'ME')),
        isTrue,
      );
    });
  });

  group('timing', () {
    test('calm is 200-250 ms; every moment is 600-800 ms', () {
      expect(calmDuration.inMilliseconds, inInclusiveRange(200, 250));
      for (final m in [
        UsualLineColumns.moment,
        EffortBelt.moment,
        TraceStamp.moment,
        UsualBandRange.moment,
        DuelBar.moment,
        PackLaneStrip.moment,
        EvidenceMeter.moment,
      ]) {
        expect(m.inMilliseconds, inInclusiveRange(600, 800));
      }
    });

    Widget clock(List<double> seen, {bool play = true, VisualBeat? beat}) =>
        VisualClock(
          beat: beat ?? VisualBeat.calm,
          moment: const Duration(milliseconds: 700),
          play: play,
          t: null,
          builder: (context, t) {
            seen.add(t);
            return const SizedBox();
          },
        );

    testWidgets('calm plays once over the calm length, then holds', (
      tester,
    ) async {
      final seen = <double>[];
      await tester.pumpWidget(host(clock(seen)));
      expect(seen.last, 0);
      await tester.pump(const Duration(milliseconds: 110));
      expect(seen.last, inExclusiveRange(0, 1));
      await tester.pump(calmDuration);
      expect(seen.last, 1);
      expect(tester.hasRunningAnimations, isFalse);
      // Hidden and shown again (play false, then true): never again.
      await tester.pumpWidget(host(clock(seen, play: false)));
      await tester.pumpWidget(host(clock(seen)));
      await tester.pump(const Duration(milliseconds: 50));
      expect(seen.last, 1);
    });

    testWidgets('a moment takes its own length', (tester) async {
      final seen = <double>[];
      await tester.pumpWidget(host(clock(seen, beat: VisualBeat.moment)));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(calmDuration);
      expect(seen.last, lessThan(1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(seen.last, 1);
    });

    testWidgets('not shown yet: the first frame waits at 0', (tester) async {
      final seen = <double>[];
      await tester.pumpWidget(host(clock(seen, play: false)));
      await tester.pump(const Duration(seconds: 1));
      expect(seen.last, 0);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('hidden (a muted ticker): waits at 0, plays once shown', (
      tester,
    ) async {
      final seen = <double>[];
      Widget hidden(bool on) =>
          host(TickerMode(enabled: on, child: clock(seen)));
      await tester.pumpWidget(hidden(false));
      await tester.pump(const Duration(seconds: 1));
      expect(seen.last, 0);
      await tester.pumpWidget(hidden(true));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(calmDuration);
      await tester.pump(const Duration(milliseconds: 50));
      expect(seen.last, 1);
    });

    testWidgets('reduced motion: the last frame at once', (tester) async {
      final seen = <double>[];
      await tester.pumpWidget(host(clock(seen), still: true));
      expect(seen.last, 1);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('removed mid-play or never played: disposed cleanly', (
      tester,
    ) async {
      final seen = <double>[];
      await tester.pumpWidget(host(clock(seen)));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(host(const SizedBox()));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(host(clock(seen), still: true));
      await tester.pumpWidget(host(const SizedBox()));
      await tester.pumpWidget(host(clock(seen, play: false)));
      await tester.pumpWidget(host(const SizedBox()));
      expect(tester.takeException(), isNull);
    });
  });

  group('bad data', () {
    testWidgets('evidence meter: a count below zero shows nothing lit', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(EvidenceMeter(filled: 3, of: -2, t: 1, look: look)),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('evidence meter: 30 ticks fit a 360 phone', (tester) async {
      await tester.pumpWidget(
        host(EvidenceMeter(filled: 12, of: 30, t: 1, look: look)),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
