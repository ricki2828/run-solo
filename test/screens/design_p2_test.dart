import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/map/map_surface.dart';
import 'package:run_solo/map/route_builder.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/session_codec.dart';
import 'package:run_solo/screens/live_map_view.dart';
import 'package:run_solo/screens/plan_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/inrun_moments.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart' show contrastRatio;
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/widgets/activity_map.dart';
import 'package:run_solo/widgets/compare_card.dart';
import 'package:run_solo/widgets/fit_column.dart';
import 'package:run_solo/widgets/gps_bar.dart';
import 'package:run_solo/widgets/rank_chip.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import 'compare_card_test.dart' show km3, show;
import 'inrun_moment_test.dart' show eventSpec, gone, moment, step;

/// The 29-Dec-2026 design review, P2: what each fix must keep true.
void main() {
  void view(WidgetTester tester, double h, double scale) {
    tester.view.physicalSize = Size(1080, h * 3);
    // The status bar and the gesture bar of a real phone.
    tester.view.padding = const FakeViewPadding(top: 72, bottom: 72);
    tester.view.viewPadding = const FakeViewPadding(top: 72, bottom: 72);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  group('P2-1: the boards', () {
    final base = DateTime.utc(2026, 9, 5, 6);
    Future<void> open(
      WidgetTester tester,
      List<double> speeds, {
      double scale = 1,
    }) async {
      await pumpApp(
        tester,
        fakeServices(
          files: [
            for (final (i, mps) in speeds.indexed)
              eventRunFile(
                n: i + 1,
                start: base.add(Duration(days: const [0, 7, 9][i])),
                eventName: 'parkrun',
                mps: mps,
              ),
          ],
        ),
        home: const ProgressScreen(initialTab: ProgressTab.boards),
      );
      await pumpTimes(tester, 6);
      view(tester, 3200, scale);
      await pumpTimes(tester, 6);
    }

    final cards = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> &&
          k.value.startsWith('board-card-') &&
          !k.value.startsWith('board-card-pace-') &&
          k.value != 'board-card-tags';
    });
    final strip = find.byKey(const ValueKey('boards-latest-best'));

    testWidgets('the new best is not said again in the first row', (
      tester,
    ) async {
      await open(tester, [3.2, 3.6]);
      expect(strip, findsOneWidget);
      expect(
        find.descendant(of: strip, matching: find.text('NEW BEST · COURSE 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cards, matching: find.text('Course 1')),
        findsNothing,
      );
      expect(find.text('5K'), findsOneWidget);
      // With a filter on there is no strip, so its row is there.
      await tester.tap(find.byKey(const ValueKey('boards-filter-parkrun')));
      await pumpTimes(tester, 4);
      expect(strip, findsNothing);
      expect(
        find.descendant(of: cards, matching: find.text('Course 1')),
        findsOneWidget,
      );
    });

    testWidgets('it stays when a newer run was not the best', (tester) async {
      await open(tester, [3.2, 3.6, 3.4]);
      expect(strip, findsOneWidget);
      expect(
        find.descendant(of: cards, matching: find.text('Course 1')),
        findsOneWidget,
      );
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets('best line and tags are one line each x$scale', (
        tester,
      ) async {
        await open(tester, [3.2, 3.6], scale: scale);
        final best = find.text('2 runs · best');
        expect(best, findsWidgets);
        for (final e in best.evaluate()) {
          final p = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byElementPredicate((x) => x == e),
              matching: find.byType(RichText),
            ),
          );
          expect(p.size.width, p.getMaxIntrinsicWidth(double.infinity));
        }
        final tags = find.byKey(const ValueKey('board-card-tags'));
        expect(tags, findsWidgets);
        for (var i = 0; i < tags.evaluate().length; i++) {
          final mids = [
            for (final e
                in find
                    .descendant(of: tags.at(i), matching: find.byType(Text))
                    .evaluate())
              tester
                  .getCenter(find.byElementPredicate((x) => x == e))
                  .dy
                  .round(),
          ];
          expect(
            mids.reduce((a, b) => a > b ? a : b) -
                mids.reduce((a, b) => a < b ? a : b),
            lessThan(3),
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('P2-2: the week tabs keep one line and one height x1.3', (
    tester,
  ) async {
    DateTime at() => DateTime(2026, 9, 22, 10);
    await pumpApp(
      tester,
      fakeServices(
        plan: engine.BlockPlanner.build(
          lane: engine.IdentityLane.aerobic,
          perWeek: 3,
          start: DateTime(2026, 9, 14),
        ),
      ),
      home: PlanScreen(now: at),
    );
    view(tester, 800, 1.3);
    await pumpTimes(tester, 6);
    final label = find.textContaining(' · now');
    expect(label, findsOneWidget);
    final p = tester.renderObject<RenderParagraph>(
      find.descendant(of: label, matching: find.byType(RichText)),
    );
    expect(p.size.width, p.getMaxIntrinsicWidth(double.infinity));
    double h(int w) =>
        tester.getSize(find.byKey(ValueKey('plan-tab-$w'))).height;
    expect(h(2), h(1));
    expect(h(2), h(3));
  });

  test('P2-2: Share pack reads at 5:1; the green on its well at 4.5:1', () {
    expect(
      contrastRatio(HeroColour.onField, HeroColour.violetAction),
      greaterThanOrEqualTo(5),
    );
    for (final ground in [Ledger.card2, Ledger.bg, Ledger.card]) {
      expect(contrastRatio(Ledger.success, ground), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('P2-3: a rank chip is 44 dp tall, its tap area more', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: Center(
          child: RankChip(label: '#2 of 4', onTap: () {}),
        ),
      ),
    );
    await pumpTimes(tester, 2);
    expect(
      tester.getSize(find.byKey(const ValueKey('rank-chip'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(
      tester
          .getSize(
            find.descendant(
              of: find.byType(RankChip),
              matching: find.byType(InkWell),
            ),
          )
          .height,
      greaterThanOrEqualTo(48),
    );
  });

  group('a phone with no map: no tall empty route box', () {
    const flat = RouteGeometry(
      points: [GeoPoint(1.3, 103.8), GeoPoint(1.3, 103.80001)],
      markers: [],
      bounds: GeoBounds(south: 1.3, west: 103.8, north: 1.3, east: 103.80001),
    );
    test('a very short flat line is flat too', () {
      expect(routeIsFlat(flat), isTrue);
    });

    test('a real map needs Google with Play services, or a pack over it', () {
      bool real(MapSurfaceFactory m, {bool gms = true}) =>
          drawsRealMap(m, flat, terrain: true, gms: gms);
      expect(real(const FakeMapSurfaceFactory(available: true)), isTrue);
      expect(
        real(const FakeMapSurfaceFactory(available: true), gms: false),
        isFalse,
      );
      expect(real(const FakeMapSurfaceFactory()), isFalse);
      // A pack of another area only, no Play services: no map for this run.
      expect(real(const _PackOnly(covers: false), gms: false), isFalse);
      expect(real(const _PackOnly(covers: true), gms: false), isTrue);
    });

    for (final gms in [true, false]) {
      testWidgets('run detail, Play services $gms', (tester) async {
        final run = fourByFourFile(
          n: 1,
          start: DateTime.utc(2026, 9, 10, 6),
          workSecPerKm: 284,
        );
        await pumpApp(
          tester,
          fakeServices(
            files: [run],
            maps: const FakeMapSurfaceFactory(available: true),
            permissions: FakePermissionsGateway(
              snapshot: PermissionSnapshot(
                fineLocation: true,
                gmsAvailable: gms,
              ),
            ),
          ),
          home: RunDetailScreen(runId: run.id),
        );
        await pumpTimes(tester, 6);
        final size = tester.getSize(find.byKey(const ValueKey('map-card-0')));
        expect(size.height, gms ? closeTo(size.width * 3 / 4, 0.5) : 88);
      });
    }
  });

  group('text size 1.3 (and 1.0): nothing runs over the bottom', () {
    for (final h in [640.0, 720.0, 800.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('every phase, splits too, at 360x$h x$scale', (
          tester,
        ) async {
          // An overflow anywhere fails the test by itself.
          view(tester, h, scale);
          const kinds = [
            '4x4',
            '400s',
            'event',
            'laps',
            'free',
            'trail',
            'cooper',
          ];
          for (final kind in kinds) {
            final fake = FakeRecorderGateway(now: () => testNow)
              ..scriptedHr = 150
              ..liveSecPerKm = 300;
            if (kind == 'trail') fake.trailProgress = _behind;
            final services = fakeServices(
              recorder: fake,
              settings: const AppSettings(onboardingDone: true),
              maps: const FakeMapSurfaceFactory(available: true),
            );
            await services.recording.start(
              switch (kind) {
                'laps' => RecordMode.laps,
                'free' => RecordMode.free,
                'trail' => RecordMode.trail,
                'cooper' => RecordMode.cooper,
                _ => RecordMode.intervals,
              },
              switch (kind) {
                '4x4' => fourByFourSpec(),
                '400s' =>
                  engine.SessionCatalogue.fourHundreds.defaults.toPigeon(),
                'event' => eventSpec(),
                _ => null,
              },
              Units.km,
            );
            // pumpApp sets its own view first: the page opens in this one.
            await pumpApp(tester, services, home: const SizedBox());
            view(tester, h, scale);
            await tester.pump();
            tester
                .state<NavigatorState>(find.byType(Navigator).first)
                .pushNamed(Routes.recording);
            await pumpTimes(tester, 6);
            await step(tester, fake, 30);
            if (kind == '4x4' || kind == '400s' || kind == 'cooper') {
              await services.recording.startReps();
            }
            if (kind == 'laps') await fake.lap(LapSource.button);
            await pumpTimes(tester, 3);
            final phases = <Phase>{};
            var cards = 0;
            for (final sec in [5, 30, 60, 146, 5, 60, 120, 30]) {
              await step(tester, fake, sec);
              await gone(tester);
              phases.add(services.recording.snapshot.phase);
              fake.emitCompare(km3());
              await tester.pump(Duration.zero);
              await tester.pump(const Duration(milliseconds: 200));
              if (find.byType(CompareCard).evaluate().isNotEmpty) cards++;
              expect(tester.takeException(), isNull, reason: '$kind +$sec');
              await tester.pump(const Duration(seconds: 3));
            }
            expect(cards, greaterThan(0), reason: '$kind: no card seen');
            if (kind == '4x4') {
              expect(phases, containsAll([Phase.work, Phase.recovery]));
            }
          }
        });
      }
    }
  });

  group('the map page while the moment band is up', () {
    for (final h in [640.0, 720.0, 800.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('metres left, NUMBERS and GPS: clear of it, or gone, '
            '360x$h x$scale', (tester) async {
          view(tester, h, scale);
          final fake = FakeRecorderGateway(now: () => testNow)
            ..scriptedHr = 150
            ..liveSecPerKm = 300;
          final services = fakeServices(
            recorder: fake,
            settings: const AppSettings(onboardingDone: true),
            maps: const FakeMapSurfaceFactory(available: true),
          );
          await services.recording.start(
            RecordMode.intervals,
            fourByFourSpec(),
            Units.km,
          );
          await pumpApp(tester, services, pushRoute: Routes.recording);
          view(tester, h, scale);
          await pumpTimes(tester, 6);
          await services.recording.startReps();
          await pumpTimes(tester, 3);
          await tester.tap(find.byKey(const ValueKey('page-dots')));
          await settleAnimations(tester);
          await step(tester, fake, 240);
          await step(tester, fake, 1);
          await tester.pump(const Duration(milliseconds: 200));
          final band = tester.getRect(moment(InrunMomentKind.repDone));
          for (final f in [
            find.byKey(const ValueKey('next-step')),
            find.byKey(const ValueKey('page-numbers-button')),
            find.byType(GpsBar),
          ]) {
            clearOrGone(tester, f, band);
          }
          await gone(tester);
        });
      }
    }
  });

  group('laps: the lap time leads and the map is one swipe away', () {
    for (final (h, scale) in [
      (640.0, 1.0),
      (640.0, 1.3),
      (720.0, 1.0),
      (720.0, 1.3),
      (760.0, 1.3),
      (800.0, 1.0),
      (800.0, 1.3),
    ]) {
      for (final lost in [false, true]) {
        testWidgets('360x$h x$scale, GPS lost $lost', (tester) async {
          final fake = FakeRecorderGateway(now: () => testNow)
            ..scriptedHr = 150
            ..liveSecPerKm = 300;
          final services = fakeServices(
            recorder: fake,
            settings: const AppSettings(onboardingDone: true),
            maps: const FakeMapSurfaceFactory(available: true),
          );
          await services.recording.start(RecordMode.laps, null, Units.km);
          await pumpApp(tester, services, pushRoute: Routes.recording);
          view(tester, h, scale);
          await pumpTimes(tester, 6);
          await step(tester, fake, 100);
          await fake.lap(LapSource.button);
          fake.gpsLost = lost;
          await step(tester, fake, 60);
          await gone(tester);
          expect(tester.takeException(), isNull);
          double drawn(String k) =>
              tester.getRect(find.byKey(ValueKey(k))).height;
          expect(drawn('timer'), greaterThan(36));
          await tester.tap(find.byKey(const ValueKey('page-dots')));
          await settleAnimations(tester);
          if (h >= 720) {
            final live = tester.getRect(
              find.byKey(const ValueKey('map-ignore-touches')),
            );
            expect(live.height, greaterThanOrEqualTo(LiveMapView.minMapHeight));
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('Free Run: the distance leads on every phone', () {
    for (final (w, h) in [
      (360.0, 640.0),
      (360.0, 800.0),
      (393.0, 852.0),
      (412.0, 860.0),
      (412.0, 915.0),
    ]) {
      for (final hr in [true, false]) {
        testWidgets('${w}x$h, strap $hr', (tester) async {
          final fake = FakeRecorderGateway(now: () => testNow)
            ..scriptedHr = hr ? 150 : null;
          final services = fakeServices(
            recorder: fake,
            settings: const AppSettings(onboardingDone: true),
            maps: const FakeMapSurfaceFactory(available: true),
          );
          await services.recording.start(RecordMode.free, null, Units.km);
          await pumpApp(tester, services, pushRoute: Routes.recording);
          view(tester, h, 1);
          tester.view.physicalSize = Size(w * 3, h * 3);
          await pumpTimes(tester, 6);
          await step(tester, fake, 120);
          double size(String k) =>
              tester.widget<Text>(find.byKey(ValueKey(k))).style!.fontSize!;
          expect(size('free-distance'), greaterThan(size('timer') * 1.18));
          expect(size('run-average'), size('timer'));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('text 1.3 on a short phone, everything at once', () {
    testWidgets('page 2 of a phone with no map: readouts only', (tester) async {
      view(tester, 640, 1.3);
      final fake = FakeRecorderGateway(now: () => testNow)
        ..emitRoute = true
        ..scriptedHr = 150
        ..elevGainM = 124
        ..elevLossM = 87
        ..gradePct = 6
        ..trailProgress = _behind;
      final services = fakeServices(
        recorder: fake,
        settings: const AppSettings(onboardingDone: true),
      );
      await services.recording.start(RecordMode.trail, null, Units.km);
      await pumpApp(tester, services, pushRoute: Routes.recording);
      view(tester, 640, 1.3);
      await pumpTimes(tester, 6);
      fake.gpsLost = true;
      await step(tester, fake, 200);
      await gone(tester);
      await tester.tap(find.byKey(const ValueKey('page-dots')));
      await settleAnimations(tester);
      await step(tester, fake, 5);
      expect(tester.takeException(), isNull);
    });

    for (final h in [640.0, 720.0]) {
      testWidgets('a trail with both gaps, OFF ROUTE and no GPS: both pages, '
          '360x$h', (tester) async {
        view(tester, h, 1.3);
        final fake = FakeRecorderGateway(now: () => testNow)
          ..emitRoute = true
          ..scriptedHr = 150
          ..elevGainM = 124
          ..elevLossM = 87
          ..gradePct = 6
          ..trailProgress = _behind;
        final services = fakeServices(
          recorder: fake,
          settings: const AppSettings(onboardingDone: true),
          maps: const FakeMapSurfaceFactory(available: true),
        );
        await services.recording.start(RecordMode.trail, null, Units.km);
        await pumpApp(tester, services, pushRoute: Routes.recording);
        view(tester, h, 1.3);
        await pumpTimes(tester, 6);
        await step(tester, fake, 200);
        await gone(tester);
        expect(tester.takeException(), isNull);
        fake.gpsLost = true;
        await step(tester, fake, 5);
        await pumpTimes(tester, 3);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('page-dots')));
        await settleAnimations(tester);
        await step(tester, fake, 5);
        expect(
          tester.getRect(find.byType(LiveMapView)).left,
          inInclusiveRange(0, 40),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the split card fills the page though the page is drawn '
        'smaller', (tester) async {
      view(tester, 640, 1.3);
      final fake = FakeRecorderGateway(now: () => testNow)
        ..scriptedHr = 150
        ..liveSecPerKm = 300;
      final services = fakeServices(
        recorder: fake,
        settings: const AppSettings(onboardingDone: true),
      );
      await services.recording.start(
        RecordMode.intervals,
        fourByFourSpec(),
        Units.km,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      view(tester, 640, 1.3);
      await pumpTimes(tester, 6);
      await services.recording.startReps();
      // Into the recovery: a rep shows no card.
      await step(tester, fake, 250);
      await gone(tester);
      final page = tester.renderObject<RenderFitColumn>(
        find.byType(FitColumn).first,
      );
      expect(page.scale, lessThan(1));
      await show(tester, fake, km3());
      final whole = tester.getRect(find.byType(FitColumn).first);
      final card = tester.getRect(find.byType(CompareCard));
      expect(card.left, closeTo(whole.left, 0.5));
      expect(card.right, closeTo(whole.right, 0.5));
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('FitColumn', () {
    Future<RenderFitColumn> show(
      WidgetTester tester,
      List<Widget> children, {
      double height = 200,
      double minFlex = 0,
    }) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              height: height,
              child: FitColumn(minFlex: minFlex, children: children),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      return tester.renderObject(find.byType(FitColumn));
    }

    testWidgets('fits: as it is, the flexible child takes the rest', (
      tester,
    ) async {
      const flex = ValueKey('flex');
      final r = await show(tester, const [
        SizedBox(height: 120),
        Expanded(child: SizedBox(key: flex)),
      ]);
      expect(r.scale, 1);
      expect(tester.getSize(find.byKey(flex)).height, 80);
    });

    testWidgets('minFlex: the flexible child keeps its room', (tester) async {
      const flex = ValueKey('flex');
      final r = await show(tester, const [
        SizedBox(height: 180),
        Expanded(child: SizedBox(key: flex)),
      ], minFlex: 60);
      expect(r.scale, closeTo(200 / 240, 0.01));
      expect(tester.getSize(find.byKey(flex)).height, greaterThanOrEqualTo(60));
    });

    testWidgets('a hair too tall is no overflow', (tester) async {
      final r = await show(tester, const [SizedBox(height: 200.005)]);
      expect(r.scale, lessThan(1));
    });

    testWidgets('too tall: smaller, full width, and taps land', (tester) async {
      var taps = 0;
      const last = ValueKey('last');
      final r = await show(tester, [
        const SizedBox(height: 300),
        GestureDetector(
          onTap: () => taps++,
          child: const ColoredBox(
            key: last,
            color: Color(0xFF000000),
            child: SizedBox(height: 100),
          ),
        ),
      ]);
      expect(r.scale, closeTo(0.5, 0.01));
      final rect = tester.getRect(find.byKey(last));
      expect(rect.width, closeTo(360, 0.1));
      expect(rect.bottom, lessThanOrEqualTo(200.01));
      await tester.tapAt(rect.bottomRight - const Offset(2, 2));
      expect(taps, 1);
    });

    testWidgets('a child that grows with the width settles too', (
      tester,
    ) async {
      const box = ValueKey('box');
      await show(tester, const [
        AspectRatio(key: box, aspectRatio: 1.5),
        SizedBox(height: 100),
      ], height: 300);
      expect(tester.getRect(find.byKey(box)).width, closeTo(360, 0.1));
    });

    testWidgets('a child that changes its own size is fitted again', (
      tester,
    ) async {
      final h = ValueNotifier<double>(100);
      addTearDown(h.dispose);
      final r = await show(tester, [
        ValueListenableBuilder(
          valueListenable: h,
          builder: (_, v, _) => SizedBox(height: v),
        ),
        const Spacer(),
      ]);
      expect(r.scale, 1);
      h.value = 400;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(r.scale, closeTo(0.5, 0.01));
      h.value = 100;
      await tester.pump();
      expect(r.scale, 1);
    });
  });

  group('the controls while the moment band is up', () {
    testWidgets('MAP and the GPS bar stay put, and MAP still works', (
      tester,
    ) async {
      final fake = FakeRecorderGateway(now: () => testNow);
      final services = fakeServices(
        recorder: fake,
        settings: const AppSettings(onboardingDone: true),
        maps: const FakeMapSurfaceFactory(available: true),
      );
      await services.recording.start(RecordMode.free, null, Units.km);
      await pumpApp(tester, services, pushRoute: Routes.recording);
      view(tester, 800, 1);
      await pumpTimes(tester, 4);
      await step(tester, fake, 340);
      await tester.pump(const Duration(milliseconds: 200));
      expect(moment(InrunMomentKind.distanceMark), findsOneWidget);
      final map = find.byKey(const ValueKey('page-map-button'));
      expect(opacityOver(tester, map), 1);
      expect(
        opacityOver(tester, find.byKey(const ValueKey('free-distance'))),
        0,
      );
      await tester.tap(map);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(find.byKey(const ValueKey('map-page-distance')), findsOneWidget);
      await gone(tester);
    });

    for (final (h, scale) in [
      (640.0, 1.0),
      (640.0, 1.3),
      (720.0, 1.3),
      (800.0, 1.0),
      (800.0, 1.3),
    ]) {
      testWidgets('laps: MAP and GPS are clear of the band or gone with it, '
          '360x$h x$scale', (tester) async {
        final fake = FakeRecorderGateway(now: () => testNow)
          ..scriptedHr = 150
          ..liveSecPerKm = 300;
        final services = fakeServices(
          recorder: fake,
          settings: const AppSettings(onboardingDone: true),
          maps: const FakeMapSurfaceFactory(available: true),
        );
        await services.recording.start(RecordMode.laps, null, Units.km);
        await pumpApp(tester, services, pushRoute: Routes.recording);
        view(tester, h, scale);
        await pumpTimes(tester, 6);
        await step(tester, fake, 301);
        await tester.pump(const Duration(milliseconds: 200));
        final band = tester.getRect(moment(InrunMomentKind.distanceMark));
        final map = find.byKey(const ValueKey('page-map-button'));
        if (map.evaluate().isNotEmpty) clearOrGone(tester, map, band);
        clearOrGone(tester, find.byType(GpsBar), band);
        await gone(tester);
        await tester.pump(const Duration(milliseconds: 200));
        expect(opacityOver(tester, find.byType(GpsBar)), 1);
      });
    }

    testWidgets('a treadmill button that is not seen takes no tap', (
      tester,
    ) async {
      final fake = FakeRecorderGateway(now: () => testNow);
      final services = fakeServices(
        recorder: fake,
        settings: const AppSettings(onboardingDone: true),
      );
      await services.recording.start(
        RecordMode.intervals,
        engine.SessionCatalogue.fourHundreds.defaults.toPigeon(),
        Units.km,
        treadmillInclinePct: 1,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      await pumpTimes(tester, 4);
      await tester.tap(find.byKey(const ValueKey('start-reps')));
      await pumpTimes(tester, 4);
      await settleMoment(tester);
      final undo = find.byKey(const ValueKey('undo-rep-done'));
      final done = find.byKey(const ValueKey('rep-done'));
      expect(done.hitTestable(), findsOneWidget);
      services.recording.moment.value = const InrunMoment(
        kind: InrunMomentKind.repDone,
        label: 'REP 1 DONE',
        headline: '1:40',
        serial: 99,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(opacityOver(tester, done), 0);
      expect(done.hitTestable(), findsNothing);
      await gone(tester);
      await tester.pump(const Duration(milliseconds: 200));
      expect(opacityOver(tester, done), 1);
      expect(done.hitTestable(), findsOneWidget);
      expect(undo, findsNothing);
    });
  });
}

/// An offline map, over this run or not.
class _PackOnly extends FakeMapSurfaceFactory {
  const _PackOnly({required this.covers}) : super(available: true);
  final bool covers;
  @override
  bool needsGoogle(RouteGeometry route, {bool terrain = false}) => !covers;
}

double opacityOver(WidgetTester tester, Finder f) {
  var out = 1.0;
  tester.element(f).visitAncestorElements((e) {
    final r = e.renderObject;
    if (e.widget is FadeTransition && r is RenderAnimatedOpacity) {
      out *= r.opacity.value;
    }
    return true;
  });
  return out;
}

/// [f] is seen whole beside the band, or not seen and not tappable.
void clearOrGone(WidgetTester tester, Finder f, Rect band) {
  expect(f, findsOneWidget);
  if (tester.getRect(f).overlaps(band)) {
    expect(opacityOver(tester, f), 0, reason: '$f is cut by the band');
    expect(f.hitTestable(), findsNothing, reason: '$f taps unseen');
  } else {
    expect(opacityOver(tester, f), 1, reason: '$f fades for nothing');
  }
}

/// A known trail, behind both the best and the last run there.
final _behind = TrailProgress(
  trailId: 't1',
  name: 'Ridge loop',
  alongM: 2400,
  toGoM: 2600,
  off: false,
  aheadBestMs: -8000,
  aheadLastMs: 5000,
  lastIsBest: false,
  bestDateMs: 0,
  lastDateMs: 0,
  turnCue: false,
  inClimb: false,
  racing: 'best',
);
