import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/map/map_surface.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/screens/verdict_screen.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/widgets/chrome.dart';
import 'package:run_solo/widgets/hold_button.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// Opens the closed-by-default "All splits" expander.
Future<void> openAllSplits(WidgetTester tester) async {
  final toggle = find.byKey(const ValueKey('all-splits-toggle'));
  await scrollTo(tester, toggle);
  await tester.tap(toggle);
  await pumpTimes(tester, 2);
}

/// Run detail (brief §4.7, addendum A4) against the fake map surface.
void main() {
  /// A figure in the coloured header, unit included.
  Finder heroFigure(String value) => find.descendant(
    of: find.byKey(const ValueKey('detail-hero')),
    matching: find.text(value),
  );

  final d1 = DateTime.utc(2026, 9, 10, 6);

  testWidgets('4x4: header, map, rep table, recoveries collapsed, zone strip', (
    tester,
  ) async {
    final r = fourByFourFile(n: 1, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    // The bar says where we are; the heading names the run, once.
    expect(
      find.descendant(of: find.byType(RunAppBar), matching: find.text('RUN')),
      findsOneWidget,
    );
    expect(find.text('NORWEGIAN 4X4'), findsNothing);
    expect(find.byKey(const ValueKey('fake-map')), findsOneWidget);
    // The chart leads; the tables sit behind "All splits".
    expect(find.byKey(const ValueKey('rep-bars-chart')), findsOneWidget);
    expect(find.text('Rep 1'), findsNothing);
    await openAllSplits(tester);
    expect(find.text('Rep 1'), findsOneWidget);
    expect(find.text('Rep 4'), findsOneWidget);
    expect(find.text('Rec 1'), findsNothing);
    await scrollTo(tester, find.text('RECOVERIES'));
    await tester.tap(find.text('RECOVERIES'));
    await pumpTimes(tester, 2);
    await scrollTo(tester, find.text('Rec 1'));
    expect(find.text('Rec 1'), findsOneWidget);
    await scrollTo(tester, find.textContaining('WHAT COUNTED'));
    expect(find.textContaining('WHAT COUNTED'), findsOneWidget);
    await scrollTo(tester, find.text('HOLD TO DELETE'));
    expect(find.text('Fix laps'), findsOneWidget);
    expect(find.text('HOLD TO DELETE'), findsOneWidget);
    // Phase 3: no weather chip anywhere.
    expect(find.textContaining('°'), findsNothing);
  });

  // True pace: one breakdown line on run detail when hills or heat moved the
  // pace, with the caveat that they are estimates.
  group('true pace breakdown', () {
    engine.RunSidecar hotSidecar(String id) => engine.RunSidecar(
      runId: id,
      weather: engine.WeatherRecord(
        status: engine.WeatherStatus.ok,
        fetchedAt: d1,
        latR: -33.9,
        lonR: 151.2,
        tempC: 30,
        rh: 65,
        dewPointC: 22,
        adj: engine.HeatModel.of(tempC: 30, dewPointC: 22).fraction,
      ).toJson(),
    );
    final breakdown = RegExp(
      r'^True pace \d+:\d\d/km = actual \d+:\d\d(, (hills|downhill) (\d+ s|\d+:\d\d) (faster|slower))?'
      r'(, heat (\d+ s|\d+:\d\d) (faster|slower))?( \(\+\d+\.\d%, rough\))?$',
    );

    Text line(WidgetTester tester) => tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('true-pace-breakdown')),
            matching: find.byType(Text),
          )
          .first,
    );

    testWidgets('a hilly, hot Free run: hills and heat both named', (
      tester,
    ) async {
      final r = withElevation(freeRunFile(n: 81, start: d1, seconds: 1800));
      await pumpApp(
        tester,
        fakeServices(files: [r], sidecars: {r.id: hotSidecar(r.id)}),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      expect(find.byKey(const ValueKey('true-pace-breakdown')), findsOneWidget);
      final text = line(tester).data!;
      expect(text, matches(breakdown));
      expect(text, contains(', hills '));
      expect(text, contains(', heat '));
      expect(find.text('Hills and heat are estimates.'), findsOneWidget);
      // The elevation card carries the same true pace, as an estimate.
      await scrollTo(tester, find.textContaining('TRUE PACE (ESTIMATE)'));
      expect(find.textContaining('TRUE PACE (ESTIMATE)'), findsOneWidget);
    });

    testWidgets('a hot flat run names only the heat', (tester) async {
      final r = freeRunFile(n: 82, start: d1, seconds: 1800);
      await pumpApp(
        tester,
        fakeServices(files: [r], sidecars: {r.id: hotSidecar(r.id)}),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      final text = line(tester).data!;
      expect(text, matches(breakdown));
      expect(text, contains(', heat '));
      expect(text, isNot(contains('hills')));
    });

    testWidgets('a flat, cool run has no breakdown (true pace is actual)', (
      tester,
    ) async {
      final r = freeRunFile(n: 83, start: d1, seconds: 1800);
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      expect(find.byKey(const ValueKey('true-pace-breakdown')), findsNothing);
      expect(find.textContaining('estimate'), findsNothing);
    });

    testWidgets('too hot to compare: no true pace inside the weather card', (
      tester,
    ) async {
      final r = withElevation(freeRunFile(n: 85, start: d1, seconds: 1800));
      await pumpApp(
        tester,
        fakeServices(
          files: [r],
          sidecars: {
            r.id: engine.RunSidecar(
              runId: r.id,
              weather: engine.WeatherRecord(
                status: engine.WeatherStatus.ok,
                fetchedAt: d1,
                latR: -33.9,
                lonR: 151.2,
                tempC: 40,
                rh: 55,
                dewPointC: 29,
              ).toJson(),
            ),
          },
        ),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      final breakdownCard = find.byKey(const ValueKey('true-pace-breakdown'));
      expect(breakdownCard, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('weather-chip')),
          matching: breakdownCard,
        ),
        findsNothing,
      );
    });

    testWidgets('a session reads on its work pace', (tester) async {
      final r = fourByFourFile(n: 84, start: d1);
      await pumpApp(
        tester,
        fakeServices(files: [r], sidecars: {r.id: hotSidecar(r.id)}),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      expect(line(tester).data, startsWith('True work pace '));
      expect(line(tester).data, contains(', heat '));
    });
  });

  testWidgets(
    'test: tiles show the 12:00 window and the prime score (27-Sep)',
    (tester) async {
      final r = cooperTestFile(n: 3, start: d1);
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      // The header tiles show the test's own window, not the 19:00, 3.89 km
      // session (his 12:31 / 2.78 km report); the splits below still
      // describe the full recording, which is true session data.
      expect(
        heroFigure('12:00'),
        findsOneWidget,
        reason: 'time tile is the window',
      );
      expect(
        heroFigure('2.88 km'),
        findsOneWidget,
        reason: 'distance tile is the test distance',
      );
      expect(heroFigure('53'), findsOneWidget);
    },
  );

  testWidgets('auto-pauses: moving time sits under elapsed when they differ, '
      'once', (tester) async {
    final base = freeRunFile(n: 31, start: d1, seconds: 1800);
    final stopped = base.copyWith(
      pauses: const [
        engine.Span(300000, 330000, auto: true), // a red light
        engine.Span(900000, 975000, auto: true),
      ],
    );
    await pumpApp(
      tester,
      fakeServices(files: [stopped]),
      home: RunDetailScreen(runId: stopped.id),
    );
    await pumpTimes(tester, 6);
    // 30:00 elapsed, 105 s stopped.
    expect(heroFigure('30:00'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('detail-moving'))).data,
      'Moving 28:15, paused 1:45',
    );
    // The zone card's sum is the same rule.
    await scrollTo(tester, find.byKey(const ValueKey('time-in-zone-sum')));
    expect(find.text('28:15 moving + 1:45 paused'), findsOneWidget);
    expect(find.text('= 30:00 elapsed'), findsOneWidget);
    expect(find.textContaining('2 stops, not in'), findsOneWidget);

    // No stops: no extra line in the header.
    await pumpApp(
      tester,
      fakeServices(files: [base]),
      home: RunDetailScreen(runId: base.id),
    );
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('detail-moving')), findsNothing);
    expect(heroFigure('30:00'), findsOneWidget);
    await scrollTo(tester, find.byKey(const ValueKey('time-in-zone-sum')));
    expect(find.text('30:00 moving, no stops'), findsOneWidget);
  });

  testWidgets('INT run with no reps still shows eight KM splits', (
    tester,
  ) async {
    final free = freeRunFile(n: 29, start: d1, seconds: 2884);
    final r = free.copyWith(mode: engine.RunMode.intervals);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('unit-splits')), findsOneWidget);
    await openAllSplits(tester);
    await scrollTo(tester, find.text('KM SPLITS'));
    expect(find.byKey(const ValueKey('run-distance-splits')), findsOneWidget);
    expect(find.text('KM SPLITS'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
  });

  testWidgets('splits: a stop is left out, then counted; a tap says the rest', (
    tester,
  ) async {
    // 6:00/km. 70 s in km 3, by auto-pause, then 20 s by hand in km 5.
    final r = withElevation(
      withStops(
        freeRunFile(n: 93, start: d1, seconds: 2884, secPerKm: 360),
        stops: const [
          engine.Span(800000, 870000, auto: true),
          engine.Span(1600000, 1620000),
        ],
      ),
    );
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    await scrollTo(tester, find.byKey(const ValueKey('split-3')));
    String pace(int km) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(ValueKey('split-$km')),
            matching: find.byType(Text),
          ),
        )
        .elementAt(1)
        .data!;
    int seconds(String s) =>
        int.parse(s.split(':')[0]) * 60 + int.parse(s.split(':')[1]);
    final moving = seconds(pace(3));
    expect(find.text('2 stops left out'), findsOneWidget);
    expect(find.text('1:10 stop left out'), findsOneWidget);
    expect((moving - seconds(pace(2))).abs(), lessThan(10));

    await scrollTo(tester, find.byKey(const ValueKey('splits-elapsed')));
    await tester.tap(find.byKey(const ValueKey('splits-elapsed')));
    await pumpTimes(tester, 2);
    expect(find.text('2 stops counted'), findsOneWidget);
    expect(seconds(pace(3)), moving + 70);

    await scrollTo(tester, find.byKey(const ValueKey('split-3')));
    await tester.tap(find.byKey(const ValueKey('split-3')));
    await pumpTimes(tester, 6);
    expect(find.text('KM 3'), findsOneWidget);
    expect(find.text('Auto-pause at 13:20'), findsOneWidget);
    expect(find.text('1:10'), findsOneWidget);
    expect(find.text('Climb'), findsOneWidget);
    expect(find.textContaining('mostly Z'), findsOneWidget);
  });

  testWidgets('a long run shows ten splits, and the rest on a tap', (
    tester,
  ) async {
    final r = freeRunFile(n: 95, start: d1, seconds: 7200);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    final all = find.byKey(const ValueKey('splits-show-all'));
    await scrollTo(tester, all);
    expect(find.byKey(const ValueKey('split-10')), findsOneWidget);
    expect(find.byKey(const ValueKey('split-11')), findsNothing);
    await tester.tap(all);
    await pumpTimes(tester, 2);
    expect(find.byKey(const ValueKey('split-19')), findsOneWidget);
    expect(all, findsNothing);
  });

  testWidgets('a run cut by a recording gap says so, as neither', (
    tester,
  ) async {
    final r = withStops(
      freeRunFile(n: 94, start: d1, seconds: 1800),
      stops: const [engine.Span(300000, 330000)],
      gaps: const [engine.Span(900000, 1000000)],
    );
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('detail-moving'))).data,
      'Moving 27:50, paused 0:30, not recorded 1:40',
    );
    await scrollTo(tester, find.byKey(const ValueKey('time-in-zone-sum')));
    expect(
      find.text('27:50 moving + 0:30 paused + 1:40 not recorded'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('time-in-zone-row-gap')), findsOneWidget);
  });

  // About 2.5 km when recording stops, 3.7 km when it is back.
  final jumped = withStops(
    freeRunFile(n: 96, start: d1, seconds: 2400),
    gaps: const [engine.Span(900000, 1000000)],
    gapJumpM: 1200,
  );

  testWidgets('a km mark lost in a recording gap: no pace beside it', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(files: [jumped]),
      home: RunDetailScreen(runId: jumped.id),
    );
    await pumpTimes(tester, 6);
    for (final (n, lost) in [(2, false), (3, true), (4, true), (5, false)]) {
      final row = find.byKey(ValueKey('split-$n'));
      await scrollTo(tester, row);
      Finder inRow(String text) =>
          find.descendant(of: row, matching: find.text(text));
      expect(inRow('Not recorded'), lost ? findsOneWidget : findsNothing);
      expect(inRow('--'), lost ? findsOneWidget : findsNothing);
    }
    final third = find.byKey(const ValueKey('split-3'));
    await scrollTo(tester, third);
    await tester.tap(third);
    await settleAnimations(tester);
    expect(find.text('Moving, recorded part'), findsOneWidget);
    expect(find.text('Moving pace'), findsNothing);
  });

  test('Home draws no bar for a split with a lost mark', () async {
    final d = (await fakeServices(files: [jumped]).history.load(jumped.id))!;
    final bars = splitBarsOf(
      d.analysis.freeRun,
      Units.km,
      Units.km,
      run: d.run,
    );
    expect(
      [for (final b in bars.take(5)) b.paceSecPerKm == null],
      [false, false, true, true, false],
    );
  });

  testWidgets('rep bars: tap a rep for pace, heart rate, time in band', (
    tester,
  ) async {
    final r = fourByFourFile(n: 94, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    final area = find.byKey(const ValueKey('rep-chart-area'));
    await scrollTo(tester, area);
    final rect = tester.getRect(area);
    await tester.tapAt(Offset(rect.left + 40, rect.top + 36 * 1.5));
    await pumpTimes(tester, 2);
    final readout = tester
        .widget<Text>(find.byKey(const ValueKey('rep-readout')))
        .data!;
    expect(readout, startsWith('Rep 2 · 4:'));
    expect(readout, contains('bpm'));
    expect(readout, contains('% in band'));
  });

  testWidgets('a miles run: chart and table both read pace per mile', (
    tester,
  ) async {
    // 6:00/km is 9:39/mi. The file's splits are per mile; the table used to
    // show them as if per km (15:32).
    final km = freeRunFile(n: 92, start: d1, seconds: 2884);
    final r = engine.RunFile.fromJson(
      (jsonDecode(jsonEncode(km.toJson())) as Map<String, Object?>)
        ..['units'] = 'mi',
    );
    await pumpApp(
      tester,
      fakeServices(
        files: [r],
        settings: const AppSettings(onboardingDone: true, units: Units.mi),
      ),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    await scrollTo(tester, find.byKey(const ValueKey('split-2')));
    expect(find.text('PER-MILE SPLITS'), findsOneWidget);
    expect(find.text('Mile 2'), findsOneWidget);
    expect(find.text('9:39'), findsWidgets);
    expect(find.text('15:32'), findsNothing);
  });

  testWidgets('indoor: no route box at all, no map', (tester) async {
    final r = fourByFourFile(n: 2, start: d1, indoor: true);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(find.text('Indoor run, no route'), findsNothing);
    expect(find.byKey(const ValueKey('fake-map')), findsNothing);
  });

  testWidgets('map failed to load: one line with Retry, not an empty card', (
    tester,
  ) async {
    final r = freeRunFile(n: 3, start: d1);
    await pumpApp(
      tester,
      fakeServices(
        files: [r],
        maps: const FakeMapSurfaceFactory(available: true, failLoad: true),
      ),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(find.text('Map failed to load'), findsOneWidget);
    expect(find.byKey(const ValueKey('map-failed-line')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('map-failed-line'))).height,
      lessThan(80),
    );
    expect(find.byType(RouteShape), findsNothing);
    // Retry puts the map card back (which, with this fake, fails again).
    await tester.tap(find.byKey(const ValueKey('map-retry')));
    await tester.pump();
    expect(find.byKey(const ValueKey('map-failed-line')), findsNothing);
    await pumpTimes(tester, 3);
    expect(find.byKey(const ValueKey('map-failed-line')), findsOneWidget);
  });

  testWidgets('no Google Play services: message, route still drawn', (
    tester,
  ) async {
    final r = freeRunFile(n: 3, start: d1);
    await pumpApp(
      tester,
      fakeServices(
        files: [r],
        maps: const FakeMapSurfaceFactory(available: true),
        permissions: FakePermissionsGateway(
          snapshot: const PermissionSnapshot(
            fineLocation: true,
            gmsAvailable: false,
          ),
        ),
      ),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(find.text('Map needs Google Play services'), findsOneWidget);
    expect(find.byType(RouteShape), findsOneWidget);
  });

  testWidgets('tap the map card → full-screen map with a close button', (
    tester,
  ) async {
    final r = freeRunFile(n: 3, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    await tester.tap(find.byKey(const ValueKey('fake-map')));
    await settleAnimations(tester);
    expect(find.byType(FullScreenMap), findsOneWidget);
    await tester.tap(find.byTooltip('Close map'));
    await settleAnimations(tester);
    expect(find.byType(FullScreenMap), findsNothing);
  });

  testWidgets('Laps run: lap table with fastest lap', (tester) async {
    final r = lapsRunFile(n: 4, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(
      find.text('LAPS RUN'),
      findsNothing,
      reason: 'not repeated in the bar',
    );
    await scrollTo(tester, find.text('LAP SPREAD'));
    expect(find.text('Lap 2'), findsOneWidget, reason: 'fastest lap tile');
    expect(find.text('LAP SPREAD'), findsOneWidget);
    expect(find.text('Fix laps', skipOffstage: false), findsNothing);
  });

  testWidgets('Free run: splits, no fix laps', (tester) async {
    final r = freeRunFile(n: 5, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    expect(
      find.text('FREE RUN'),
      findsNothing,
      reason: 'not repeated in the bar',
    );
    await scrollTo(tester, find.byKey(const ValueKey('splits-average')));
    expect(find.text('PER-KM SPLITS'), findsOneWidget);
    expect(find.text('Fix laps', skipOffstage: false), findsNothing);
  });

  testWidgets('hold to delete removes the run', (tester) async {
    final r = freeRunFile(n: 6, start: d1);
    final services = fakeServices(files: [r]);
    await pumpApp(tester, services, home: RunDetailScreen(runId: r.id));
    await pumpTimes(tester, 6);
    await scrollTo(tester, find.byType(HoldButton));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldButton)),
    );
    await settleAnimations(tester, const Duration(seconds: 2));
    await gesture.up();
    await pumpTimes(tester, 3);
    expect(await services.history.load(r.id), isNull);
  });

  testWidgets('missing file: says so, never crashes', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: const RunDetailScreen(runId: 'nope'),
    );
    await pumpTimes(tester, 4);
    expect(find.textContaining('File missing'), findsOneWidget);
  });

  group('elevation', () {
    testWidgets('a free run with elevation: card, totals, climb per km', (
      tester,
    ) async {
      final r = withElevation(freeRunFile(n: 71, start: d1, seconds: 1800));
      final e = engine.RunElevation.of(r)!;
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(tester, find.byKey(const ValueKey('elevation-card')));
      expect(find.byKey(const ValueKey('elevation-card')), findsOneWidget);
      expect(find.text('${e.ascentM.round()} m'), findsWidgets);
      expect(find.textContaining('TRUE PACE (ESTIMATE)'), findsOneWidget);
      // Each split names its climb.
      final km = e.unitClimbs(1000).first.ascentM;
      final row = find.byKey(const ValueKey('split-1'), skipOffstage: false);
      await tester.ensureVisible(row);
      await pumpTimes(tester, 2);
      expect(
        find.descendant(
          of: row,
          matching: find.text('${km >= 0.5 ? '+' : ''}${km.round()} m climb'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a run with no elevation shows no card and no climb column', (
      tester,
    ) async {
      final r = freeRunFile(n: 72, start: d1, seconds: 1800);
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      expect(find.byKey(const ValueKey('elevation-card')), findsNothing);
      expect(find.text('CLIMB'), findsNothing);
    });

    testWidgets('a Laps run gets a climb cell per lap', (tester) async {
      final r = withElevation(lapsRunFile(n: 73, start: d1));
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(tester, find.byKey(const ValueKey('elevation-card')));
      expect(find.byKey(const ValueKey('elevation-card')), findsOneWidget);
      await openAllSplits(tester);
      await scrollTo(tester, find.text('CLIMB').last);
      expect(find.text('CLIMB'), findsWidgets); // the table column
    });
  });

  // VO2 effort gate: the run says why it did not set VO2.
  group('effort gate line', () {
    engine.LiveCandidate candidate(String id, double? hr, {int days = 3}) {
      final e = engine.RunBestEfforts(
        efforts: {
          engine.BestEffortDistance.k5: engine.BestEffort(
            distance: engine.BestEffortDistance.k5,
            elapsedMs: 1800 * 1000,
            startMs: 0,
            startOffsetM: 0,
            splitsMs: const [],
            avgHr: hr,
          ),
        },
        fromStartSplitsMs: const [],
      );
      return engine.LiveCandidate(
        engine.BoardInput(
          runId: id,
          date: d1.subtract(Duration(days: days)),
          mode: engine.RunMode.free,
          efforts: e.efforts,
        ),
        engine.RunDerived(bestEfforts: e),
      );
    }

    Future<void> open(WidgetTester tester, double? hr) async {
      final r = fourByFourFile(n: 1, start: d1);
      await pumpApp(
        tester,
        fakeServices(
          files: [r],
          live: LiveContextSource.prepared([candidate(r.id, hr)]),
        ),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
    }

    testWidgets('an easy run says so', (tester) async {
      await open(tester, 130);
      expect(find.byKey(const ValueKey('easy-effort-vo2')), findsOneWidget);
      expect(find.text('Easy effort: not used for VO2'), findsOneWidget);
    });

    testWidgets('no HR and nothing to compare with says so', (tester) async {
      await open(tester, null);
      expect(find.text('No heart rate: not used for VO2 yet'), findsOneWidget);
    });

    testWidgets('a hard run has no line', (tester) async {
      await open(tester, 175);
      expect(find.byKey(const ValueKey('easy-effort-vo2')), findsNothing);
    });
  });

  group('Ledger hero (PR-D)', () {
    Future<void> openHot(WidgetTester tester, {double textScale = 1}) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final r = fourByFourFile(n: 1, start: d1);
      await pumpApp(
        tester,
        fakeServices(
          files: [r],
          sidecars: {
            r.id: engine.RunSidecar(
              runId: r.id,
              weather: engine.WeatherRecord(
                status: engine.WeatherStatus.ok,
                fetchedAt: d1,
                latR: -33.9,
                lonR: 151.2,
                tempC: 28,
                rh: 62,
                dewPointC: 21,
                adj: engine.HeatModel.of(tempC: 28, dewPointC: 21).fraction,
              ).toJson(),
            ),
          },
        ),
        home: RunDetailScreen(runId: r.id),
      );
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      await pumpTimes(tester, 6);
    }

    testWidgets('one hero holds the verdict, said once, and it opens', (
      tester,
    ) async {
      await openHot(tester);
      final hero = find.byKey(const ValueKey('detail-hero'));
      expect(hero, findsOneWidget);
      expect(
        find.descendant(of: hero, matching: find.text('BASELINE SET')),
        findsOneWidget,
      );
      expect(find.text('BASELINE SET'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('detail-verdict')));
      await pumpTimes(tester, 6);
      expect(find.byType(VerdictScreen), findsOneWidget);
    });

    testWidgets('the heat pace is said once, in the weather card', (
      tester,
    ) async {
      await openHot(tester);
      final chip = find.byKey(const ValueKey('weather-chip'));
      expect(
        find.descendant(
          of: chip,
          matching: find.byKey(const ValueKey('true-pace-breakdown')),
        ),
        findsOneWidget,
      );
      expect(find.text('HEAT-ADJ EST.'), findsNothing);
      // One line: the percentage rides on it, with the (i).
      expect(find.byKey(const ValueKey('weather-note')), findsNothing);
      expect(find.textContaining('a rough estimate'), findsNothing);
      expect(find.textContaining('%, rough)'), findsOneWidget);
      expect(find.byKey(const ValueKey('weather-info')), findsOneWidget);
    });

    testWidgets('360 wide at 1.3: the hero figures stay big', (tester) async {
      await openHot(tester, textScale: 1.3);
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.text('41:00')).height,
        greaterThanOrEqualTo(30),
      );
      // Nothing in the hero keeps the old pastel's ink: every text is white
      // on teal, except the lime chip's ink and the ghost numeral.
      final hero = find.byKey(const ValueKey('detail-hero'));
      var checked = 0;
      for (final element
          in find
              .descendant(of: hero, matching: find.byType(RichText))
              .evaluate()) {
        final text = element.widget as RichText;
        bool inside(String key) => find
            .descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byElementPredicate((e) => e == element),
            )
            .evaluate()
            .isNotEmpty;
        final expected = inside('detail-record-chip')
            ? HeroColour.onLime
            : inside('detail-ghost')
            ? HeroColour.ghost
            : HeroColour.onField;
        expect(
          text.text.style?.color,
          expected,
          reason: text.text.toPlainText(),
        );
        checked++;
      }
      expect(checked, greaterThan(5));
    });

    testWidgets('teal field; lime chip only for a real record', (tester) async {
      await openHot(tester);
      final hero = tester.widget<Material>(
        find.byKey(const ValueKey('detail-hero')),
      );
      expect(hero.color, HeroColour.teal);
      // BASELINE SET: nothing to celebrate, no chip.
      expect(find.byKey(const ValueKey('detail-record-chip')), findsNothing);
      // The ghost numeral is decoration: out of semantics.
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('detail-ghost')),
          matching: find.byType(ExcludeSemantics),
        ),
        findsWidgets,
      );
    });

    // Three runs, the last more than 1% faster than every prior: a best.
    Future<void> openBest(WidgetTester tester, {double textScale = 1}) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final r1 = fourByFourFile(n: 1, start: d1, workSecPerKm: 284);
      final r2 = fourByFourFile(
        n: 2,
        start: DateTime.utc(2026, 9, 14, 6),
        workSecPerKm: 282,
      );
      final r3 = fourByFourFile(
        n: 3,
        start: DateTime.utc(2026, 9, 18, 6),
        workSecPerKm: 255,
      );
      await pumpApp(
        tester,
        fakeServices(
          files: [r1, r2, r3],
          sidecars: {
            r3.id: engine.RunSidecar(
              runId: r3.id,
              title: 'Tuesday hill repeats before the long weekend',
            ),
          },
        ),
        home: RunDetailScreen(runId: r3.id),
      );
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      await pumpTimes(tester, 6);
    }

    testWidgets('a best of the year earns the lime chip', (tester) async {
      await openBest(tester);
      expect(find.byKey(const ValueKey('detail-record-chip')), findsOneWidget);
      expect(find.text('NEW BEST'), findsOneWidget);
      final chipText = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('detail-record-chip')),
          matching: find.byType(RichText),
        ),
      );
      expect(chipText.text.style?.color, HeroColour.onLime);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('360x640 at $scale: the head, chip and all, fits', (
        tester,
      ) async {
        await openBest(tester, textScale: scale);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('detail-record-chip')),
          findsOneWidget,
        );
      });
    }

    testWidgets('360x640 at 2.0: the baseline head fits', (tester) async {
      await openHot(tester, textScale: 2.0);
      expect(tester.takeException(), isNull);
    });
  });
}
