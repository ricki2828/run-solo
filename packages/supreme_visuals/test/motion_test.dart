import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

/// The calm motion kit: the odometer never counts down, plays once and
/// locks, and nothing is left ticking. Synthetic figures only.
void main() {
  const style = TextStyle(fontSize: 20);

  Widget host(Widget child, {bool still = false}) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  );

  group('odometerPositions', () {
    test('every wheel only ever moves forwards, never past its digit', () {
      for (final text in ['8,420', '5:42 /km', '07', '999']) {
        final before = odometerPositions(text, 0);
        var last = [for (final p in before) p ?? 0.0];
        for (var s = 1; s <= 100; s++) {
          final now = odometerPositions(text, s / 100);
          for (var i = 0; i < now.length; i++) {
            final p = now[i];
            if (p == null) continue;
            expect(
              p,
              greaterThanOrEqualTo(last[i]),
              reason: '"$text" wheel $i went back at t=${s / 100}',
            );
            expect(p, lessThanOrEqualTo((text.codeUnitAt(i) - 0x30) + 1e-9));
            last[i] = p;
          }
        }
      }
    });

    test('starts on 0 and ends on the real digit; others never turn', () {
      expect(odometerPositions('8,420', 0), [0.0, null, 0.0, 0.0, 0.0]);
      expect(odometerPositions('8,420', 1), [8.0, null, 4.0, 2.0, 0.0]);
      expect(odometerPositions('5:42 /km', 1), [
        5.0,
        null,
        4.0,
        2.0,
        null,
        null,
        null,
        null,
      ]);
    });

    test('the end never depends on the clock overshooting', () {
      expect(odometerPositions('9', 1.0)[0], 9.0);
      expect(odometerPositions('9', 2.0)[0], 9.0);
    });
  });

  group('Odometer', () {
    testWidgets('rolls once, then is plain text and schedules no frames', (
      tester,
    ) async {
      await tester.pumpWidget(host(const Odometer('8,420', style: style)));
      // Mid-roll: wheels, not the final text.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('8,420'), findsNothing);
      expect(find.byKey(const ValueKey('odometer-wheel-0')), findsOneWidget);
      await tester.pump(entranceDuration);
      await tester.pump();
      expect(find.text('8,420'), findsOneWidget);
      expect(find.byKey(const ValueKey('odometer-wheel-0')), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a smaller figure arriving later is shown, never rolled down', (
      tester,
    ) async {
      await tester.pumpWidget(host(const Odometer('8,420', style: style)));
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(const Odometer('7,420', style: style)));
      expect(find.text('7,420'), findsOneWidget);
      expect(find.byKey(const ValueKey('odometer-wheel-0')), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('7,420'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a change mid-roll locks on the new figure at once', (
      tester,
    ) async {
      await tester.pumpWidget(host(const Odometer('8,420', style: style)));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(host(const Odometer('3,100', style: style)));
      expect(find.text('3,100'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('3,100'), findsOneWidget);
    });

    testWidgets('play false waits, showing the real figure, then rolls', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(const Odometer('42', style: style, play: false)),
      );
      expect(find.text('42'), findsOneWidget);
      // Nothing ticking: settling returns at once (it would time out if not).
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(host(const Odometer('42', style: style)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('odometer-wheel-0')), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('42'), findsOneWidget);
    });

    testWidgets('reduced motion: the final figure at once', (tester) async {
      await tester.pumpWidget(
        host(const Odometer('8,420', style: style), still: true),
      );
      expect(find.text('8,420'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.byKey(const ValueKey('odometer-wheel-0')), findsNothing);
    });

    testWidgets('a reader hears the figure, not ten digits per wheel', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const Odometer('8,420', style: style)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.bySemanticsLabel('8,420'), findsOneWidget);
      await tester.pumpAndSettle();
      handle.dispose();
    });

    testWidgets('tabular wheels: the figure keeps its width (to 2 px)', (
      tester,
    ) async {
      await tester.pumpWidget(host(const Odometer('1,111', style: style)));
      await tester.pump(const Duration(milliseconds: 100));
      final mid = tester.getSize(find.byType(Odometer)).width;
      await tester.pumpAndSettle();
      final end = tester.getSize(find.byType(Odometer)).width;
      // Separate wheels and one run of text differ by kerning at most.
      expect(mid, closeTo(end, 2));
    });
  });

  group('kMotionKitPlays', () {
    tearDown(() => kMotionKitPlays = true);

    testWidgets('off: the final figure and dots at once, nothing ticking', (
      tester,
    ) async {
      kMotionKitPlays = false;
      await tester.pumpWidget(
        host(
          Column(
            children: [
              const Odometer('8,420', style: style),
              SettleDots(
                count: 2,
                index: 0,
                active: Colors.black,
                idle: Colors.grey,
              ),
            ],
          ),
        ),
      );
      expect(find.text('8,420'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('FirstVisible', () {
    Widget scroller(List<bool> log) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: 200,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(width: double.infinity, height: 600),
                  FirstVisible(
                    builder: (context, seen) {
                      log.add(seen);
                      return const SizedBox(
                        width: 100,
                        height: 80,
                        key: ValueKey('card'),
                      );
                    },
                  ),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('off screen: not seen; scrolled to: seen, once, for good', (
      tester,
    ) async {
      final log = <bool>[];
      await tester.pumpWidget(scroller(log));
      await tester.pump();
      expect(log.last, isFalse);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -500),
      );
      await tester.pump();
      await tester.pump();
      expect(log.last, isTrue);
      // Scrolled away again: still seen.
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, 500),
      );
      await tester.pump();
      expect(log.last, isTrue);
      expect(log.where((s) => s).isNotEmpty, isTrue);
    });

    testWidgets('a taller window brings it into view without a scroll', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final log = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(width: double.infinity, height: 900),
                  FirstVisible(
                    builder: (context, seen) {
                      log.add(seen);
                      return const SizedBox(width: 100, height: 80);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(log.last, isFalse);
      tester.view.physicalSize = const Size(800, 1600);
      await tester.pump();
      await tester.pump();
      expect(log.last, isTrue);
    });

    testWidgets('no scroll view: seen at once', (tester) async {
      final log = <bool>[];
      await tester.pumpWidget(
        host(
          FirstVisible(
            builder: (context, seen) {
              log.add(seen);
              return const SizedBox(height: 20);
            },
          ),
        ),
      );
      await tester.pump();
      expect(log.last, isTrue);
    });
  });

  group('SlidingPill', () {
    Widget pill(int index, {bool still = false}) => host(
      SizedBox(
        width: 300,
        height: 40,
        child: SlidingPill(
          index: index,
          count: 3,
          color: Colors.black,
          child: const SizedBox.expand(),
        ),
      ),
      still: still,
    );

    testWidgets('rests on its segment, slides on change, then stops', (
      tester,
    ) async {
      await tester.pumpWidget(pill(0));
      final pillFinder = find.byKey(const ValueKey('sliding-pill'));
      expect(tester.getTopLeft(pillFinder).dx, closeTo(0, 0.01));
      await tester.pumpWidget(pill(2));
      await tester.pump(const Duration(milliseconds: 60));
      final mid = tester.getTopLeft(pillFinder).dx;
      expect(mid, greaterThan(0));
      expect(mid, lessThan(200));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(pillFinder).dx, closeTo(200, 0.01));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('settles inside about 220 ms', (tester) async {
      await tester.pumpWidget(pill(0));
      await tester.pumpWidget(pill(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('sliding-pill'))).dx,
        closeTo(100, 6),
      );
    });

    testWidgets('reduced motion jumps', (tester) async {
      await tester.pumpWidget(pill(0, still: true));
      await tester.pumpWidget(pill(2, still: true));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('sliding-pill'))).dx,
        closeTo(200, 0.01),
      );
    });
  });

  group('SettleDots', () {
    Widget dots(int index, {bool still = false}) => host(
      SettleDots(
        count: 3,
        index: index,
        active: Colors.black,
        idle: Colors.grey,
      ),
      still: still,
    );

    testWidgets('the showing dot is wide; it moves in 220 ms and rests', (
      tester,
    ) async {
      await tester.pumpWidget(dots(0));
      // The pill itself, not the margin round it.
      Size dot(int i) => tester.getSize(
        find.descendant(
          of: find.byKey(ValueKey('settle-dot-$i')),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(dot(0).width, 18);
      expect(dot(1).width, 6);
      await tester.pumpWidget(dots(1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(dot(0).width, inExclusiveRange(6, 18));
      await tester.pumpAndSettle();
      expect(dot(0).width, 6);
      expect(dot(1).width, 18);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('reduced motion: at once', (tester) async {
      await tester.pumpWidget(dots(0, still: true));
      await tester.pumpWidget(dots(2, still: true));
      await tester.pump();
      expect(
        tester
            .getSize(
              find.descendant(
                of: find.byKey(const ValueKey('settle-dot-2')),
                matching: find.byType(DecoratedBox),
              ),
            )
            .width,
        18,
      );
    });
  });

  group('SettleExpand', () {
    Widget panel(bool open, {bool still = false}) => host(
      SettleExpand(
        open: open,
        child: const SizedBox(width: 100, height: 80, key: ValueKey('body')),
      ),
      still: still,
    );

    testWidgets('opens and closes in 220 ms, then rests', (tester) async {
      await tester.pumpWidget(panel(false));
      expect(find.byKey(const ValueKey('body')), findsNothing);
      await tester.pumpWidget(panel(true));
      await tester.pump(const Duration(milliseconds: 100));
      final mid = tester.getSize(find.byType(SettleExpand)).height;
      expect(mid, inExclusiveRange(0, 80));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(SettleExpand)).height, 80);
      await tester.pumpWidget(panel(false));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(SettleExpand)).height, 0);
    });
  });

  group('barRise', () {
    test('each bar lands exactly on 1, the first bar first', () {
      for (var i = 0; i < 8; i++) {
        expect(barRise(0, i, 8), 0);
        expect(barRise(1, i, 8), 1);
      }
      expect(barRise(0.3, 0, 8), greaterThan(barRise(0.3, 7, 8)));
    });

    test('never above its final height, never going back', () {
      var last = 0.0;
      for (var s = 0; s <= 100; s++) {
        final v = barRise(s / 100, 3, 8);
        expect(v, inInclusiveRange(0, 1));
        expect(v, greaterThanOrEqualTo(last));
        last = v;
      }
    });

    test('no bars: nothing to rise', () => expect(barRise(0.5, 0, 0), 1));
  });
}
