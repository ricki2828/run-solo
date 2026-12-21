import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/chrome.dart';
import 'package:run_solo/widgets/glide.dart';
import 'package:run_solo/widgets/odometer_distance.dart';
import 'package:run_solo/widgets/pressable.dart';
import 'package:run_solo/widgets/rolling_number.dart';

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
  theme: runSoloTheme(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Scaffold(body: Center(child: child)),
  ),
);

double _scaleOf(WidgetTester tester) => tester
    .widget<ScaleTransition>(
      find.descendant(
        of: find.byType(Pressable),
        matching: find.byType(ScaleTransition),
      ),
    )
    .scale
    .value;

void main() {
  group('Pressable', () {
    testWidgets('springs down on touch and back on release', (tester) async {
      await _app(const Pressable(child: SizedBox(width: 80, height: 80)))
          .pumpIn(tester);
      expect(_scaleOf(tester), 1);
      final g = await tester.startGesture(
        tester.getCenter(find.byType(Pressable)),
      );
      await tester.pump(); // the ticker starts on the next frame
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scaleOf(tester), closeTo(0.97, 0.015));
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(_scaleOf(tester), closeTo(1, 0.005));
    });

    testWidgets('lets go when the finger drifts (a scroll)', (tester) async {
      await _app(const Pressable(child: SizedBox(width: 80, height: 80)))
          .pumpIn(tester);
      final g = await tester.startGesture(
        tester.getCenter(find.byType(Pressable)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scaleOf(tester), closeTo(0.97, 0.015), reason: 'pressed first');
      await g.moveBy(const Offset(0, 40));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(_scaleOf(tester), closeTo(1, 0.005));
      await g.up();
    });

    testWidgets('reduced motion: no scale', (tester) async {
      await _app(
        const Pressable(child: SizedBox(width: 80, height: 80)),
        reduced: true,
      ).pumpIn(tester);
      final g = await tester.startGesture(
        tester.getCenter(find.byType(Pressable)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scaleOf(tester), 1);
      await g.up();
    });

    testWidgets('disabled is just the child', (tester) async {
      await _app(
        const Pressable(enabled: false, child: SizedBox(width: 8, height: 8)),
      ).pumpIn(tester);
      expect(
        find.descendant(
          of: find.byType(Pressable),
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );
    });
  });

  group('Pressable haptics and disable', () {
    final clicks = <String>[];
    setUp(() {
      clicks.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              clicks.add('${call.arguments}');
            }
            return null;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('clicks on a tap, not on a scroll-drift', (tester) async {
      await tester.pumpWidget(
        _app(
          const Pressable(haptic: true, child: SizedBox(width: 80, height: 80)),
        ),
      );
      final c = tester.getCenter(find.byType(Pressable));
      final tap = await tester.startGesture(c);
      expect(clicks, isEmpty, reason: 'nothing on the down');
      await tap.up();
      expect(clicks, hasLength(1));
      final drag = await tester.startGesture(c);
      await drag.moveBy(const Offset(0, 40));
      await drag.up();
      expect(clicks, hasLength(1), reason: 'a drift is a scroll');
    });

    testWidgets('disabled mid-press rests at 1', (tester) async {
      Widget w(bool on) => _app(
        Pressable(enabled: on, child: const SizedBox(width: 80, height: 80)),
      );
      await tester.pumpWidget(w(true));
      await tester.startGesture(tester.getCenter(find.byType(Pressable)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(w(false));
      await tester.pumpWidget(w(true));
      expect(_scaleOf(tester), 1);
    });
  });

  group('GlideSelector', () {
    Widget sel(int index) => _app(
      SizedBox(
        width: 300,
        height: 48,
        child: GlideSelector(
          count: 3,
          index: index,
          pill: const ColoredBox(color: Colors.black),
          builder: (context, pos) => Text('pos ${pos.toStringAsFixed(2)}'),
        ),
      ),
    );

    testWidgets('glides to the new cell, then rests exactly on it', (
      tester,
    ) async {
      await tester.pumpWidget(sel(0));
      await tester.pumpWidget(sel(2));
      await tester.pump(const Duration(milliseconds: 60));
      final mid = tester.widget<Text>(find.textContaining('pos'));
      final p = double.parse(mid.data!.split(' ').last);
      expect(p, greaterThan(0));
      expect(p, lessThan(2));
      await tester.pumpAndSettle();
      expect(find.text('pos 2.00'), findsOneWidget);
      expect(
        tester.hasRunningAnimations,
        isFalse,
        reason: 'the spring snaps to its end',
      );
    });

    testWidgets('reduced motion jumps', (tester) async {
      Widget r(int i) => _app(
        SizedBox(
          width: 300,
          height: 48,
          child: GlideSelector(
            count: 3,
            index: i,
            pill: const SizedBox(),
            builder: (c, pos) => Text('pos ${pos.toStringAsFixed(2)}'),
          ),
        ),
        reduced: true,
      );
      await tester.pumpWidget(r(0));
      await tester.pumpWidget(r(1));
      await tester.pump();
      expect(find.text('pos 1.00'), findsOneWidget);
    });
  });

  group('RollingText', () {
    setUp(() => kRollingNumbers = true);
    tearDown(() => kRollingNumbers = false);

    Widget roll(String text, {bool fromZero = false, bool reduced = false}) =>
        _app(
          RollingText(
            text,
            style: RunSoloType.display44,
            textKey: const ValueKey('t'),
            fromZero: fromZero,
          ),
          reduced: reduced,
        );

    testWidgets('rests as one plain Text with the final string', (
      tester,
    ) async {
      await tester.pumpWidget(roll('7 IN 10', fromZero: true));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('t')), findsNothing, reason: 'rolling');
      expect(find.byType(RollingCell), findsWidgets);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('t'))).data,
        '7 IN 10',
      );
      expect(find.byType(RollingCell), findsNothing);
    });

    testWidgets('a same-shape change rolls, a new shape snaps', (tester) async {
      await tester.pumpWidget(roll('6 IN 10'));
      await tester.pumpWidget(roll('7 IN 10'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(RollingCell), findsWidgets);
      await tester.pumpAndSettle();
      await tester.pumpWidget(roll('10 WEEKS'));
      await tester.pump();
      expect(find.byType(RollingCell), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('t'))).data,
        '10 WEEKS',
      );
    });

    testWidgets('narrow and scaled text: wraps like the settled text', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: runSoloTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(1.3),
            ),
            child: Scaffold(
              body: SizedBox(
                width: 296,
                child: RollingText(
                  '42.6 KM IN 14 RUNS THIS WEEK',
                  style: RunSoloType.display44,
                  textKey: const ValueKey('t'),
                  fromZero: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(RollingCell), findsWidgets);
      final rolling = tester.getSize(find.byType(RollingText)).height;
      await tester.pumpAndSettle();
      final settled = tester.getSize(find.byType(RollingText)).height;
      expect(tester.takeException(), isNull);
      // Test fonts are Ahem (every glyph full width), which breaks lines
      // harder than Saira; within a line is the bar here.
      expect(rolling, closeTo(settled, 60), reason: 'no big jump on settle');
    });

    testWidgets('reduced motion never rolls', (tester) async {
      await tester.pumpWidget(roll('7 IN 10', fromZero: true, reduced: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(RollingCell), findsNothing);
      expect(find.byKey(const ValueKey('t')), findsOneWidget);
    });

    testWidgets('flag off: plain text', (tester) async {
      kRollingNumbers = false;
      await tester.pumpWidget(roll('7 IN 10', fromZero: true));
      expect(find.byType(RollingCell), findsNothing);
    });
  });

  testWidgets('odometer: a digit rolls, but snaps under reduced motion', (
    tester,
  ) async {
    Widget odo(String v, bool reduced) => _app(
      OdometerDistance(value: v, style: RunSoloType.display44),
      reduced: reduced,
    );
    int texts() => find
        .descendant(
          of: find.byType(OdometerDistance),
          matching: find.byType(Text),
        )
        .evaluate()
        .length;
    await tester.pumpWidget(odo('0.40 km', false));
    await tester.pumpWidget(odo('0.41 km', false));
    await tester.pump(const Duration(milliseconds: 100));
    final rolling = texts(); // a wheel mid-roll draws two digits
    await tester.pumpAndSettle();
    await tester.pumpWidget(odo('0.41 km', true));
    await tester.pumpWidget(odo('0.42 km', true));
    await tester.pump();
    expect(texts(), lessThan(rolling));
  });

  testWidgets('bottom nav: bar glides, tap selects', (tester) async {
    AppTab cur = AppTab.home;
    late StateSetter set;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (c, s) {
            set = s;
            return SizedBox(
              width: 400,
              height: 80,
              child: BottomNav(
                current: cur,
                onSelect: (t) => set(() => cur = t),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('PROGRESS'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(cur, AppTab.trend);
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
  });
}

extension on Widget {
  Future<void> pumpIn(WidgetTester tester) => tester.pumpWidget(this);
}
