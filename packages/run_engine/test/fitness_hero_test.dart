import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// The Home fitness hero (product call 27-Sep): VO2 as the headline,
/// Cooper the gold standard, other run types updating the estimate.
void main() {
  final now = DateTime(2026, 9, 26, 9);
  // Local noon, so toLocal() keeps the day in any zone the test host uses.
  DateTime daysAgo(int d) => now.subtract(Duration(days: d)).toLocal();

  BestEffort be(BestEffortDistance d, int seconds, {double? hr}) => BestEffort(
    distance: d,
    elapsedMs: seconds * 1000,
    startMs: 0,
    startOffsetM: 0,
    splitsMs: const [],
    avgHr: hr,
  );

  LiveCandidate run(
    String id, {
    DateTime? date,
    RunMode mode = RunMode.free,
    String? key,
    Map<BestEffortDistance, BestEffort> efforts = const {},
    double? cooperVo2,
    double? cooperVo2Adj,
    double? heat,
    double? wholeM,
    int? wholeMs,
    List<double?> kmHr = const [],
  }) {
    final e = RunBestEfforts(
      efforts: efforts,
      fromStartSplitsMs: [for (var k = 1; k <= kmHr.length; k++) k * 300000],
      wholeRunM: wholeM,
      wholeRunMs: wholeMs,
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: (date ?? daysAgo(3)).toUtc(),
        mode: mode,
        comparisonKey: key,
        efforts: e.efforts,
        cooperVo2: cooperVo2,
        cooperVo2Adj: cooperVo2Adj,
        heatFraction: heat ?? 0,
      ),
      RunDerived(
        bestEfforts: e,
        live: LiveFigures(kmHr: kmHr),
      ),
    );
  }

  test('VDOT conversion: a 24:30 5K effort reads about 39', () {
    expect(FitnessHero.vdot(5000, 24 * 60 * 1000 + 30000), closeTo(39.2, 0.3));
  });

  test('no observations, or none inside the window, gives no hero', () {
    expect(FitnessHero.of(const [], now: now, hr: const EffortHr(190)), isNull);
    final stale = run('s', date: daysAgo(60), cooperVo2: 50);
    expect(FitnessHero.of([stale], now: now, hr: const EffortHr(190)), isNull);
  });

  test('a Cooper test sets the headline at its prime figure', () {
    final test = run(
      't',
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: 50.0,
      cooperVo2Adj: 51.5,
    );
    final hero = FitnessHero.of([test], now: now, hr: const EffortHr(190))!;
    expect(hero.vo2, 51.5);
    expect(hero.sourceLabel, 'Cooper test');
  });

  test('a strong run raises the headline between tests', () {
    final test = run(
      't',
      date: daysAgo(6),
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: 38.0,
    );
    final fast = run(
      'f',
      date: daysAgo(2),
      efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 24 * 60 + 30)},
    );
    final hero = FitnessHero.of(
      [test, fast],
      now: now,
      hr: const EffortHr(190),
    )!;
    expect(hero.sourceLabel, '5K');
    expect(hero.vo2, greaterThan(38.0));
  });

  test('the delta compares with the same reading six weeks ago', () {
    final oldTest = run(
      'old',
      date: daysAgo(50),
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: 50.0,
    );
    final newTest = run(
      'new',
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: 51.5,
    );
    final hero = FitnessHero.of(
      [oldTest, newTest],
      now: now,
      hr: const EffortHr(190),
    )!;
    expect(hero.deltaVs6wks, closeTo(1.5, 0.001));
    // Without a prior-window observation there is no delta.
    expect(
      FitnessHero.of([newTest], now: now, hr: const EffortHr(190))!.deltaVs6wks,
      isNull,
    );
  });

  test('the spark lists the trailing twelve weeks, oldest first', () {
    LiveCandidate t(String id, int days, double vo2) => run(
      id,
      date: daysAgo(days),
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: vo2,
    );
    final a = t('a', 70, 48.0);
    final b = t('b', 30, 49.0);
    final c = t('c', 2, 51.5);
    final outside = t('z', 100, 60.0);
    final hero = FitnessHero.of(
      [a, b, c, outside],
      now: now,
      hr: const EffortHr(190),
    )!;
    expect(hero.spark, [48.0, 49.0, 51.5]);
  });

  group('effort gate: easy runs do not set VO2', () {
    const hr = EffortHr(190); // hard = average HR of 161.5 or more
    LiveCandidate fiveK(String id, int days, int seconds, {double? hr}) => run(
      id,
      date: daysAgo(days),
      efforts: {
        BestEffortDistance.k5: be(BestEffortDistance.k5, seconds, hr: hr),
      },
    );
    LiveCandidate cooper(String id, int days, double vo2) => run(
      id,
      date: daysAgo(days),
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: vo2,
    );

    test('a cruisey run with HR is excluded; a hard one counts', () {
      final easy = fiveK('easy', 3, 30 * 60, hr: 140);
      expect(FitnessHero.of([easy], now: now, hr: hr), isNull);
      final hard = fiveK('hard', 3, 24 * 60 + 30, hr: 170);
      final hero = FitnessHero.of([hard], now: now, hr: hr)!;
      expect(hero.sourceLabel, '5K');
      expect(hero.vo2, closeTo(39.2, 0.3));
      // The cut-off is 85% of max HR.
      expect(
        FitnessHero.of([fiveK('a', 3, 1470, hr: 161)], now: now, hr: hr),
        isNull,
      );
      expect(
        FitnessHero.of([fiveK('b', 3, 1470, hr: 162)], now: now, hr: hr),
        isNotNull,
      );
    });

    test('a whole run counts on half its kms in zones 4-5', () {
      LiveCandidate whole(List<double?> km) => run(
        'w',
        date: daysAgo(3),
        wholeM: 6000,
        wholeMs: 29 * 60 * 1000,
        kmHr: km,
      );
      // Average 155 (< 161.5) but every km is 80%+ of max: zone 4.
      expect(
        FitnessHero.of(
          [
            whole([155, 155, 155, 155, 155, 155]),
          ],
          now: now,
          hr: hr,
        ),
        isNotNull,
      );
      // Average 140, one km in zone 4: easy.
      expect(
        FitnessHero.of(
          [
            whole([130, 135, 138, 140, 142, 155]),
          ],
          now: now,
          hr: hr,
        ),
        isNull,
      );
    });

    test('no HR: counts within 3.0 of the best qualifying reading', () {
      final test = cooper('t', 10, 40.0);
      final near = fiveK('near', 3, 24 * 60 + 30); // 39.2
      final far = fiveK('far', 2, 30 * 60); // about 31
      expect(FitnessHero.vdot(5000, 30 * 60000), lessThan(37.0));
      final hero = FitnessHero.of([test, near, far], now: now, hr: hr)!;
      expect(hero.spark, [40.0, closeTo(39.2, 0.3)]);
      // Raising works too: a faster no-HR run lifts the headline.
      final fast = fiveK('fast', 1, 22 * 60);
      expect(
        FitnessHero.of([test, fast], now: now, hr: hr)!.vo2,
        greaterThan(40.0),
      );
    });

    test('no HR and nothing to compare with: does not count', () {
      expect(FitnessHero.of([fiveK('a', 3, 1470)], now: now, hr: hr), isNull);
      // A reference older than 42 days before the run does not count.
      expect(
        FitnessHero.of(
          [cooper('old', 45, 40.0), fiveK('a', 1, 1470)],
          now: now,
          hr: hr,
        ),
        isNull,
      );
      // Another no-HR run is not a reference.
      expect(
        FitnessHero.of(
          [fiveK('a', 3, 1470), fiveK('b', 2, 1470)],
          now: now,
          hr: hr,
        ),
        isNull,
      );
    });

    test('a past run is judged on what came before it', () {
      final early = fiveK('early', 20, 1470);
      final later = fiveK('later', 3, 1470, hr: 175);
      final hero = FitnessHero.of([early, later], now: now, hr: hr)!;
      expect(hero.spark, hasLength(1));
    });

    test('Cooper is unaffected by the gate, with or without a max HR', () {
      final t = cooper('t', 3, 47.0);
      expect(FitnessHero.of([t], now: now, hr: hr)!.vo2, 47.0);
      expect(FitnessHero.of([t], now: now, hr: const EffortHr(190))!.vo2, 47.0);
    });

    test('easy runs leave the headline: only a Cooper or hard run stays', () {
      final old = fiveK('old', 40, 1470, hr: 175);
      final easy = fiveK('easy', 3, 33 * 60, hr: 135);
      // The hard run is the headline until it leaves the 42-day window;
      // the easy run never replaces it, so the hero then falls to null
      // (the baseline prompt) rather than showing an easy reading.
      expect(FitnessHero.of([old, easy], now: now, hr: hr)!.runId, 'old');
      expect(
        FitnessHero.of(
          [old, easy],
          now: now.add(const Duration(days: 10)),
          hr: hr,
        ),
        isNull,
      );
    });

    test('gateNotes says why a run did not count', () {
      final easy = fiveK('easy', 3, 1800, hr: 140);
      final hard = fiveK('hard', 4, 1470, hr: 175);
      final noHr = fiveK('nohr', 40, 1470);
      final t = cooper('t', 5, 45.0);
      final notes = FitnessHero.gateNotes([easy, hard, t, noHr], hr: hr);
      expect(notes, {
        'easy': FitnessHero.easyNote,
        'nohr': FitnessHero.noHrNote,
      });
      // With a reference, a no-HR run far below it is slower, never "easy".
      final far = fiveK('far', 2, 36 * 60);
      expect(
        FitnessHero.gateNotes([hard, far], hr: hr)['far'],
        FitnessHero.slowerNote,
      );
    });

    test('race estimates use only hard efforts, and say why when none', () {
      final easy = fiveK('easy', 3, 22 * 60, hr: 140); // faster, but easy
      final hard = fiveK('hard', 5, 24 * 60 + 30, hr: 172);
      final onlyEasy = RaceEstimates.of([easy], now: now, hr: hr);
      expect(onlyEasy.row('5K').hasTime, isFalse);
      expect(onlyEasy.row('5K').whyNot, RaceEstimates.easyShortWhyNot);
      expect(onlyEasy.row('Half').whyNot, RaceEstimates.easyShortWhyNot);
      expect(onlyEasy.vo2, isNull);
      // The easy run is faster: a time of 24:30 proves it was gated out.
      final both = RaceEstimates.of([easy, hard], now: now, hr: hr);
      expect(both.row('5K').time, '24:30');
      // No HR: not hard, never called easy, and (11-Dec) a recent run still
      // gives a time, as run.
      final noHr = RaceEstimates.of([fiveK('x', 3, 1470)], now: now, hr: hr);
      expect(noHr.row('5K').time, '24:30');
      expect(noHr.row('5K').whyNot, isNull);
    });

    test('Home estimates and Start targets ignore easy runs', () {
      final easy = fiveK('easy', 3, 30 * 60, hr: 140);
      final h = HomeEstimates.of(
        [easy],
        now: now,
        names: EventNames.generic,
        hr: hr,
      );
      expect(h.rows, isEmpty);
      expect(h.message, HomeEstimates.easyEmptyLine);
      final hard = fiveK('hard', 3, 24 * 60 + 30, hr: 172);
      expect(
        HomeEstimates.of(
          [easy, hard],
          now: now,
          names: EventNames.generic,
          hr: hr,
        ).rows,
        isNotEmpty,
      );
      // A run its own heart rate calls easy is a jog: never a Start target.
      final parkrun = SessionSpec.parkrun('parkrun');
      expect(
        StartTarget.forSession(
          parkrun,
          runs: [easy],
          now: now,
          names: EventNames.generic,
          hr: hr,
        ),
        isNull,
      );
    });

    test('a window is hard on time in zone 4-5 even with a low average', () {
      // Km HR 140,140,165,165,165: window average 155 (< 161.5), 60% in
      // zone 4 (>= 152 from 80% of 190): hard by zone share.
      LiveCandidate windowRun(List<double?> km) => LiveCandidate(
        BoardInput(
          runId: 'w',
          date: daysAgo(3).toUtc(),
          mode: RunMode.free,
          heatFraction: 0,
        ),
        RunDerived(
          bestEfforts: RunBestEfforts(
            efforts: {
              BestEffortDistance.k5: BestEffort(
                distance: BestEffortDistance.k5,
                elapsedMs: 1500000,
                startMs: 0,
                startOffsetM: 0,
                splitsMs: const [],
                avgHr: 155,
              ),
            },
            fromStartSplitsMs: const [300000, 600000, 900000, 1200000, 1500000],
          ),
          live: LiveFigures(kmHr: km),
        ),
      );
      expect(
        FitnessHero.of(
          [
            windowRun([140, 140, 165, 165, 165]),
          ],
          now: now,
          hr: hr,
        ),
        isNotNull,
      );
      expect(
        FitnessHero.of(
          [
            windowRun([150, 150, 150, 150, 165]),
          ],
          now: now,
          hr: hr,
        ),
        isNull,
      );
    });

    test('the runner\'s own zone 4 floor is used', () {
      final run5 = run(
        'w',
        date: daysAgo(3),
        wholeM: 6000,
        wholeMs: 29 * 60 * 1000,
        kmHr: [150, 150, 150, 150, 150, 150],
      );
      // Default zones (floor 152): easy. Own zone 4 from 145: hard.
      expect(FitnessHero.of([run5], now: now, hr: hr), isNull);
      expect(
        FitnessHero.of(
          [run5],
          now: now,
          hr: const EffortHr(190, zone4Bpm: 145),
        ),
        isNotNull,
      );
    });

    test('no usable max HR: every run is judged as one without HR', () {
      final t = cooper('t', 10, 40.0);
      final easyHr = fiveK('easy', 3, 30 * 60, hr: 120); // far below 40
      final nearHr = fiveK('near', 2, 24 * 60 + 30, hr: 120); // 39.2
      final hero = FitnessHero.of(
        [t, easyHr, nearHr],
        now: now,
        hr: EffortHr.none,
      )!;
      // HR is ignored: the near run counts by VDOT, the slow one does not.
      expect(hero.spark, [40.0, closeTo(39.2, 0.3)]);
      expect(FitnessHero.of([easyHr], now: now, hr: EffortHr.none), isNull);
    });

    LiveCandidate trailRun(List<HrSpan> spans, {int days = 3, double km = 8}) =>
        LiveCandidate(
          BoardInput(
            runId: 'trail',
            runDistanceM: km * 1000,
            date: daysAgo(days).toUtc(),
            mode: RunMode.trail,
            trailDistanceM: 8000,
            trailMovingMs: 52 * 60 * 1000,
            gradeFactor: 0.88,
          ),
          RunDerived(
            // As written in production: a Trail run has no from-start splits.
            bestEfforts: const RunBestEfforts(
              efforts: {},
              fromStartSplitsMs: [],
            ),
            live: LiveFigures(wholeHr: spans),
          ),
        );

    test('a newer hard trail run never sets VO2: the road reading stays', () {
      // The shape of a real barometer trail run: one lap, hard strap HR.
      final road = fiveK('road', 20, 1500, hr: 175);
      final trail = trailRun([const HrSpan(172, 52 * 60 * 1000)]);
      final hero = FitnessHero.of([road, trail], now: now, hr: hr)!;
      expect(hero.sourceLabel, '5K');
      expect(hero.asOf.day, road.input.date.day);
      expect(FitnessHero.of([trail], now: now, hr: hr), isNull);
    });

    test('with both, an old road reading is kept over a recent trail run', () {
      final road = fiveK('road', 100, 1500, hr: 175);
      final trail = trailRun([const HrSpan(172, 52 * 60 * 1000)]);
      final hero = FitnessHero.latest([road, trail], now: now, hr: hr)!;
      expect(hero.sourceLabel, '5K');
      expect(hero.asOf.day, road.input.date.day);
    });

    test('a treadmill run never sets VO2, even with 5K figures', () {
      final belt = run(
        'belt',
        date: daysAgo(3),
        mode: RunMode.treadmill,
        efforts: {
          BestEffortDistance.k5: be(BestEffortDistance.k5, 1300, hr: 175),
        },
      );
      expect(FitnessHero.of([belt], now: now, hr: hr), isNull);
    });

    LiveCandidate belt(String id, RunMode mode, {double metres = 5000}) =>
        LiveCandidate(
          BoardInput(
            runId: id,
            date: daysAgo(3).toUtc(),
            mode: mode,
            runDistanceM: metres,
            onBelt: true,
          ),
          RunDerived(
            bestEfforts: RunBestEfforts(
              efforts: {
                BestEffortDistance.k5: be(BestEffortDistance.k5, 1300, hr: 175),
              },
              fromStartSplitsMs: const [],
            ),
          ),
        );

    test('a goal or interval session on the belt gives no VO2 input', () {
      final runs = [
        belt('goal', RunMode.intervals),
        belt('reps', RunMode.intervals),
      ];
      expect(FitnessHero.qualifyingInputs(runs, hr: hr), isEmpty);
      expect(FitnessHero.of(runs, now: now, hr: hr), isNull);
    });

    test('a trail or treadmill run of 3 km or more says why VO2 stayed', () {
      final notes = FitnessHero.gateNotes([
        trailRun([const HrSpan(172, 52 * 60 * 1000)], km: 8),
        belt('belt', RunMode.treadmill),
        belt('short', RunMode.treadmill, metres: 2000),
      ], hr: hr);
      expect(notes, {
        'trail': 'Trail run: not used for VO2',
        'belt': 'Treadmill: not used for VO2',
      });
    });

    test('HR over under 80% of the run is judged as no HR', () {
      final partial = run(
        'p',
        date: daysAgo(3),
        wholeM: 6000,
        wholeMs: 30 * 60 * 1000,
        kmHr: [175, 175], // 2 of 6 km: 10 of 30 minutes
      );
      expect(FitnessHero.of([partial], now: now, hr: hr), isNull);
    });

    test('with no usable max HR a run with HR says what to add', () {
      final withHr = fiveK('a', 3, 1470, hr: 175);
      final noHr = fiveK('b', 4, 1470);
      final notes = FitnessHero.gateNotes([withHr, noHr], hr: EffortHr.none);
      expect(notes['a'], FitnessHero.needMaxHrNote);
      expect(notes['b'], FitnessHero.noHrNote);
    });

    test('Home: recent easy runs after an older hard one say so', () {
      final older = fiveK('old', 50, 24 * 60 + 30, hr: 172);
      final easy = fiveK('easy', 3, 30 * 60, hr: 135);
      final h = HomeEstimates.of(
        [older, easy],
        now: now,
        names: EventNames.generic,
        hr: hr,
      );
      expect(h.rows, isNotEmpty);
      expect(h.sourceLines.first, endsWith(', 7 weeks ago'));
      expect(h.sourceLines.join(' '), endsWith('was 7 weeks ago.'));
    });

    test('Home: newer runs with no HR are not called easy', () {
      // Both outside the 6-week window, so the carried path (and its easy
      // line) is what this guards.
      final older = fiveK('old', 60, 24 * 60 + 30, hr: 172);
      final noHr = fiveK('nohr', 44, 30 * 60);
      final h = HomeEstimates.of(
        [older, noHr],
        now: now,
        names: EventNames.generic,
        hr: hr,
      );
      expect(h.rows, isNotEmpty);
      expect(h.sourceLines.join(' '), isNot(contains('Easy runs')));
      final only = HomeEstimates.of(
        [noHr],
        now: now,
        names: EventNames.generic,
        hr: hr,
      );
      expect(only.message, HomeEstimates.hardEmptyLine);
      // A recent run with no HR still gives a time, as run (11-Dec).
      final recent = fiveK('recent', 3, 30 * 60);
      final now30 = HomeEstimates.of(
        [recent],
        now: now,
        names: EventNames.generic,
        hr: hr,
      );
      expect(now30.message, isNull);
      expect(now30.rows.first.time, '30:00');
      expect(
        RaceEstimates.of([recent], now: now, hr: hr).row('5K').time,
        '30:00',
      );
    });

    test('the easy line never says 0 weeks or 1 weeks', () {
      String line(int days) =>
          HomeEstimates.easyStaleLine(now.subtract(Duration(days: days)), now);
      expect(line(0), endsWith('The last one was in the last week.'));
      expect(line(6), endsWith('The last one was in the last week.'));
      expect(line(7), endsWith('The last one was 1 week ago.'));
      expect(line(13), endsWith('The last one was 1 week ago.'));
      expect(line(14), endsWith('The last one was 2 weeks ago.'));
    });

    test('a paused goal run is explained once, never also called easy', () {
      // An older hard 5K, then a goal 5K broken by a pause: its whole run is
      // still offered to the gate at an easy HR.
      final older = fiveK('old', 50, 24 * 60 + 30, hr: 172);
      const miss = EffortMiss(EffortMissKind.pause, atM: 3200, goalM: 5000);
      const efforts = RunBestEfforts(
        efforts: {},
        fromStartSplitsMs: [300000, 600000, 900000, 1200000, 1500000],
        wholeRunM: 5015,
        wholeRunMs: 1800000,
        miss: miss,
      );
      final paused = LiveCandidate(
        BoardInput(
          runId: 'paused',
          date: daysAgo(3).toUtc(),
          mode: RunMode.free,
          efforts: const {},
          runDistanceM: 5015,
        ),
        const RunDerived(
          bestEfforts: efforts,
          live: LiveFigures(kmHr: [135, 135, 135, 135, 135]),
        ),
      );
      for (final runs in [
        [paused],
        [older, paused],
      ]) {
        final h = HomeEstimates.of(
          runs,
          now: now,
          names: EventNames.generic,
          hr: hr,
        );
        final text = [h.message ?? '', ...h.sourceLines].join(' ');
        expect(text, contains("didn't count: paused"));
        expect(text, isNot(contains('Easy runs do not count')));
      }
    });

    test('a hard 3.9 km run with HR is judged on its HR', () {
      // 3 whole km of HR; the 0.9 km remainder has none to measure.
      final run39 = run(
        'k',
        date: daysAgo(3),
        wholeM: 3900,
        wholeMs: 1170000,
        kmHr: [175, 175, 175],
      );
      expect(FitnessHero.of([run39], now: now, hr: hr), isNotNull);
      // The same run at an easy HR is easy, not "no HR".
      final easy39 = run(
        'e',
        date: daysAgo(3),
        wholeM: 3900,
        wholeMs: 1170000,
        kmHr: [130, 130, 130],
      );
      expect(
        FitnessHero.gateNotes([easy39], hr: hr)['e'],
        FitnessHero.easyNote,
      );
    });
  });
}
