import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/screens/weekly_story_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/board_figure_hero.dart';
import 'package:run_solo/widgets/board_spark.dart';
import 'package:run_solo/widgets/scroll_compress.dart';
import 'package:run_solo/widgets/chrome.dart';
import 'package:run_solo/widgets/glide.dart';
import 'package:run_solo/widgets/odometer_distance.dart';
import 'package:run_solo/widgets/pressable.dart';
import 'package:run_solo/widgets/rolling_number.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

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

    testWidgets('a card removed under the finger: the release is quiet', (
      tester,
    ) async {
      await _app(const Pressable(child: SizedBox(width: 80, height: 80)))
          .pumpIn(tester);
      final g = await tester.startGesture(
        tester.getCenter(find.byType(Pressable)),
      );
      await tester.pump();
      await _app(const SizedBox()).pumpIn(tester);
      await g.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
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

    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('rolling digits are the settled size at $scale', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: runSoloTheme(),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(800, 600),
                textScaler: TextScaler.linear(scale),
              ),
              child: const Scaffold(
                body: RollingText(
                  '42',
                  style: TextStyle(fontSize: 40, height: 1),
                  textKey: ValueKey('t'),
                  fromZero: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        // On screen, after every transform above it.
        final cell = tester.getRect(find.byType(RollingCell).first);
        expect(cell.height, closeTo(40 * scale, 0.5));
        await tester.pumpAndSettle();
        final settled = tester.getRect(find.byKey(const ValueKey('t')));
        expect(settled.height, closeTo(40 * scale, 0.5));
        expect(cell.width * 2, closeTo(settled.width, 1));
      });
    }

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

  testWidgets('bottom nav: pill slides, tap selects', (tester) async {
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
    await tester.tap(find.text('Progress'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(cur, AppTab.trend);
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
  });

  group('Design-10x P2: scroll compress + parallax', () {
    Widget list(ScrollCompress sc, {bool reduced = false}) => MaterialApp(
      theme: runSoloTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(
          appBar: RunAppBar(title: 'RUN SUPREME', compress: sc),
          body: ScrollCompressListener(
            controller: sc,
            child: Column(
              children: [
                ScrollParallax(scroll: sc, child: const SizedBox(height: 40)),
                Expanded(
                  child: ListView(children: const [SizedBox(height: 2000)]),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    double titleScale(WidgetTester tester) => tester
        .widget<Transform>(find.byKey(const ValueKey('compress-title')))
        .transform
        .storage[0]; // x scale
    double parallaxDy(WidgetTester tester) => tester
        .widget<Transform>(find.byKey(const ValueKey('scroll-parallax')))
        .transform
        .getTranslation()
        .y;

    test('the maths: 64 dp compresses fully, parallax 0.15x capped at 12', () {
      expect(ScrollCompress.progressOf(0), 0);
      expect(ScrollCompress.progressOf(32), 0.5);
      expect(ScrollCompress.progressOf(500), 1);
      expect(ScrollCompress.titleScaleOf(0), 1);
      expect(ScrollCompress.titleScaleOf(64), closeTo(0.72, 1e-9));
      expect(ScrollCompress.parallaxOf(40), closeTo(6, 1e-9));
      expect(ScrollCompress.parallaxOf(400), 12);
      expect(ScrollCompress.parallaxOf(-30), 0, reason: 'overscroll');
    });

    testWidgets('scrolling shrinks the title and shifts the hero', (
      tester,
    ) async {
      final sc = ScrollCompress();
      await tester.pumpWidget(list(sc));
      expect(titleScale(tester), 1);
      expect(parallaxDy(tester), 0);
      final h = tester.getSize(find.byType(RunAppBar)).height;
      await tester.drag(find.byType(ListView), const Offset(0, -32));
      await tester.pump();
      await tester.pump(); // the end notification lands in the first
      expect(sc.value, closeTo(32, 0.5));
      expect(titleScale(tester), closeTo(0.86, 0.01));
      expect(parallaxDy(tester), closeTo(4.8, 0.1));
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pump();
      await tester.pump();
      expect(titleScale(tester), closeTo(0.72, 1e-9));
      expect(parallaxDy(tester), 12);
      expect(tester.getSize(find.byType(RunAppBar)).height, h, reason: 'slot');
      // Back at the top: settled again.
      await tester.drag(find.byType(ListView), const Offset(0, 1500));
      await tester.pumpAndSettle();
      expect(titleScale(tester), 1);
      expect(parallaxDy(tester), 0);
    });

    testWidgets('reduced motion: no transform at all, any offset', (
      tester,
    ) async {
      final sc = ScrollCompress();
      await tester.pumpWidget(list(sc, reduced: true));
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pump();
      expect(find.byKey(const ValueKey('compress-title')), findsNothing);
      expect(find.byKey(const ValueKey('scroll-parallax')), findsNothing);
      expect(find.text('RUN SUPREME'), findsOneWidget);
    });
  });

  group('Design-10x P2: Home header + hero parallax', () {
    testWidgets('Home scroll compresses the title, trails the hero text', (
      tester,
    ) async {
      await pumpApp(
        tester,
        fakeServices(),
        home: HomeScreen(now: () => DateTime.utc(2026, 9, 24, 8)),
      );
      await pumpTimes(tester, 6);
      Transform t(String k) =>
          tester.widget<Transform>(find.byKey(ValueKey(k)).first);
      expect(t('compress-title').transform.storage[0], 1);
      expect(t('scroll-parallax').transform.getTranslation().y, 0);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -150),
      );
      await tester.pump();
      await tester.pump();
      final s = t('compress-title').transform.storage[0];
      expect(s, lessThan(1));
      expect(s, greaterThanOrEqualTo(ScrollCompress.minTitleScale));
      expect(
        t('scroll-parallax').transform.getTranslation().y,
        inInclusiveRange(1, ScrollCompress.maxParallax),
      );
    });
  });

  group('Design-10x P2: BoardSpark draw-in', () {
    setUp(() => kRollingNumbers = true);
    tearDown(() => kRollingNumbers = false);

    Widget spark({bool reduced = false}) => _app(
      SizedBox(
        width: 200,
        child: BoardSpark(
          values: const [5, 4, 6, 3, 7, 2, 8, 1],
          lowerBetter: true,
          best: 1,
          bestColor: Colors.cyan,
          newestColor: Colors.black,
          barColor: Colors.grey,
        ),
      ),
      reduced: reduced,
    );

    double draw(WidgetTester tester) =>
        (tester
                    .widgetList<CustomPaint>(
                      find.descendant(
                        of: find.byType(BoardSpark),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .map((c) => c.painter)
                    .whereType<BoardSparkPainter>()
                    .single
                    .draw ??
                const AlwaysStoppedAnimation<double>(1))
            .value;

    testWidgets('bars draw in once, then rest at full height', (tester) async {
      await tester.pumpWidget(spark());
      await tester.pump(); // ticker starts
      await tester.pump(const Duration(milliseconds: 150));
      final mid = draw(tester);
      expect(mid, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(draw(tester), 1);
    });

    testWidgets('reduced motion: settled on the first frame', (tester) async {
      await tester.pumpWidget(spark(reduced: true));
      expect(draw(tester), 1);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('variant flag off (tests, goldens): settled', (tester) async {
      kRollingNumbers = false;
      await tester.pumpWidget(spark());
      expect(draw(tester), 1);
    });
  });

  group('Design-10x P2: weekly story payoff', () {
    testWidgets('reduced motion: final km and full bars on the first frame', (
      tester,
    ) async {
      await pumpApp(
        tester,
        fakeServices(
          settings: const AppSettings(
            onboardingDone: true,
            reducedMotion: true,
          ),
        ),
        home: WeeklyStoryScreen(story: ProgressSnapshot.sample('month3').story),
      );
      await pumpTimes(tester, 6);
      await tester.pump();
      expect(find.byType(RollingCell), findsNothing);
      expect(find.text('42.6'), findsOneWidget);
      final y = tester
          .widget<Transform>(
            find.descendant(
              of: find.byKey(const ValueKey('story-bar-0')),
              matching: find.byType(Transform),
            ),
          )
          .transform
          .storage[5];
      expect(y, 1);
    });

    setUp(() => kRollingNumbers = true);
    tearDown(() => kRollingNumbers = false);

    Future<void> open(WidgetTester tester) async {
      await pumpApp(
        tester,
        fakeServices(),
        home: WeeklyStoryScreen(story: ProgressSnapshot.sample('month3').story),
      );
      await pumpTimes(tester, 6);
    }

    double barScaleY(WidgetTester tester, int i) => tester
        .widget<Transform>(
          find.descendant(
            of: find.byKey(ValueKey('story-bar-$i')),
            matching: find.byType(Transform),
          ),
        )
        .transform
        .storage[5];

    testWidgets('km rolls up and bars grow by scale, then rest', (
      tester,
    ) async {
      await open(tester);
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(RollingCell), findsWidgets, reason: 'km rolling');
      expect(barScaleY(tester, 0), 0, reason: 'bars start flat');
      await tester.pump(const Duration(milliseconds: 600));
      final mid = barScaleY(tester, 0);
      expect(mid, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 1600));
      expect(find.text('42.6'), findsOneWidget);
      expect(barScaleY(tester, 0), 1);
      expect(find.byType(RollingCell), findsNothing);
    });
  });

  group('Design-10x P2: Boards hero flight', () {
    final base = DateTime.utc(2026, 9, 5, 6);
    List<dynamic> files() => [
      eventRunFile(n: 1, start: base, eventName: 'parkrun', mps: 3.2),
      eventRunFile(
        n: 2,
        start: base.add(const Duration(days: 7)),
        eventName: 'parkrun',
        mps: 3.6,
      ),
    ];

    Future<String> openFirstBoard(
      WidgetTester tester, {
      required bool seen,
    }) async {
      final runs = files();
      final services = fakeServices(files: [...runs]);
      await pumpApp(tester, services, home: const ProgressScreen());
      await pumpTimes(tester, 6);
      await tester.tap(find.byKey(const ValueKey('progress-tab-boards')));
      await pumpTimes(tester, 6);
      await useTallPhoneView(tester);
      final hero = find.byType(BoardFigureHero).first;
      final key = tester.widget<BoardFigureHero>(hero).boardKey;
      if (seen) {
        services.settings.update(
          (s) => s.copyWith(pbSeen: {key: runs.last.id as String}),
        );
        await tester.pump();
      }
      await tester.ensureVisible(hero);
      await tester.tap(hero, warnIfMissed: false);
      return key;
    }

    testWidgets('the PB figure flies card to detail on one tag', (
      tester,
    ) async {
      final key = await openFirstBoard(tester, seen: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final tag = boardFigureTag(key);
      expect(
        find.byWidgetPredicate((w) => w is Hero && w.tag == tag),
        findsNWidgets(2),
        reason: 'card side and detail side share the tag',
      );
      // Mid-flight the only live figure is the shuttle in the overlay: the
      // detail's text inside the FittedBox that scales it (the real hero is a
      // placeholder while it flies), so no BoardFigureHero is above it. A
      // flight that never started leaves the figure inside its own hero.
      final figure = find.byKey(const ValueKey('board-hero'));
      expect(figure, findsOneWidget);
      expect(
        find.ancestor(of: figure, matching: find.byType(FittedBox)),
        findsOneWidget,
        reason: 'the shuttle is flying',
      );
      expect(
        find.ancestor(of: figure, matching: find.byType(BoardFigureHero)),
        findsNothing,
        reason: 'out of its hero while flying',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(figure, findsOneWidget);
      expect(
        find.ancestor(of: figure, matching: find.byType(BoardFigureHero)),
        findsOneWidget,
        reason: 'landed: the real hero',
      );
    });

    testWidgets('a new PB does not fly: its replay runs after the page is in', (
      tester,
    ) async {
      await openFirstBoard(tester, seen: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final figure = find.byKey(const ValueKey('board-hero'));
      String shown() => tester.widget<Text>(figure).data!;
      expect(
        find.ancestor(of: figure, matching: find.byType(BoardFigureHero)),
        findsOneWidget,
        reason: 'the old best must not be what flies out of the card',
      );
      final old = shown();
      // Past the page's own fade: the replay is only starting.
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump(const Duration(milliseconds: 200));
      expect(shown(), old);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(shown(), isNot(old));
    });

    testWidgets('reduced motion: the board is just there, no transition', (
      tester,
    ) async {
      await pumpApp(
        tester,
        fakeServices(files: [...files()]),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const ProgressScreen(),
          ),
        ),
      );
      await pumpTimes(tester, 6);
      await tester.tap(find.byKey(const ValueKey('progress-tab-boards')));
      await pumpTimes(tester, 6);
      await useTallPhoneView(tester);
      final hero = find.byType(BoardFigureHero).first;
      await tester.ensureVisible(hero);
      await tester.tap(hero, warnIfMissed: false);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('board-hero')), findsOneWidget);
      expect(
        ModalRoute.of(tester.element(find.byKey(const ValueKey('board-hero'))))!
            .transitionDuration,
        Duration.zero,
      );
    });
  });
}

extension on Widget {
  Future<void> pumpIn(WidgetTester tester) => tester.pumpWidget(this);
}
