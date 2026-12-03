import 'dart:convert';

import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Synthetic runners: speed rises 0.02 m/s per beat, and "fitter" adds the
/// same speed at every heart rate.
void main() {
  double speed(double hr, double extra) => 2.8 + 0.02 * (hr - 140) + extra;

  TrendRun trendRun(int i, double extra) => TrendRun(DateTime(2026, 9, 1 + i), [
    for (var k = 0; k < 5; k++)
      TrendKm(
        136 + i * 2.0 + k,
        speed(136 + i * 2.0 + k, extra) + (k.isEven ? 0.01 : -0.01),
      ),
  ]);

  List<TrendRun> period(double extra, {int runs = 4}) => [
    for (var i = 0; i < runs; i++) trendRun(i, extra),
  ];

  group('compare', () {
    test('faster at the same heart rate is up, by about the cost change', () {
      // +0.15 m/s on about 2.8 m/s is about 6.4% more running cost, about
      // 2.9 points of VO2 45.
      final r = Vo2Trend.compare(period(0), period(0.15), vo2: 45);
      expect(r.verdict, TrendVerdict.up);
      expect(r.change, closeTo(2.9, 0.3));
      expect(r.hrOverlap, Vo2Trend.thinOverlapBpm); // not under it
      expect(r.low, greaterThan(0));
      expect(r.high, greaterThanOrEqualTo(r.change! - 0.01));
      expect((r.baseRuns, r.baseKm, r.recentRuns, r.recentKm), (4, 20, 4, 20));
      expect(r.slowerWithHr, isFalse);
    });

    test('slower is down; a small change is holding steady', () {
      expect(
        Vo2Trend.compare(period(0), period(-0.15), vo2: 45).verdict,
        TrendVerdict.down,
      );
      expect(
        Vo2Trend.compare(period(0), period(0.04), vo2: 45).verdict,
        TrendVerdict.steady,
      );
    });

    test('too few runs says nothing and why', () {
      final r = Vo2Trend.compare(period(0), period(0.2, runs: 3), vo2: 45);
      expect(r.verdict, TrendVerdict.notEnough);
      expect(r.change, isNull);
      expect(r.reason, contains('the recent period'));
    });

    test('no shared heart rate range says nothing', () {
      final high = [
        for (var i = 0; i < 4; i++)
          TrendRun(DateTime(2026, 10, 1 + i), [
            for (var k = 0; k < 5; k++) TrendKm(170.0 + k, 3.3),
          ]),
      ];
      expect(
        Vo2Trend.compare(period(0), high, vo2: 45).reason,
        contains('heart rate range'),
      );
    });
  });

  /// A 1 Hz road run at one speed and heart rate.
  RunFile road(
    String id,
    DateTime start, {
    required double mps,
    required int hr,
    int seconds = 30 * 60,
    RunMode mode = RunMode.free,
    List<Span> pauses = const [],
    SessionSpec? session,
  }) => RunFile(
    id: id,
    device: 'test',
    app: 'test',
    start: start,
    end: start.add(Duration(seconds: seconds)),
    tz: 'UTC',
    mode: mode,
    session: session,
    units: Units.km,
    laps: const [],
    pauses: pauses,
    samples: [
      for (var t = 0; t <= seconds; t++)
        Sample(
          tMs: t * 1000,
          lat: -33.86 + t * mps / 111195,
          lon: 151.21,
          accM: 5,
          distM: t * mps,
          hr: hr,
        ),
    ],
  );

  group('eligible km', () {
    final start = DateTime.utc(2026, 9, 1, 6);

    test('from km 2, whole km only, at their speed', () {
      // 30 min at 3 m/s is 5.4 km: km 2 to 5.
      final kms = Vo2Trend.eligibleKm(
        road('a', start, mps: 3, hr: 145),
        maxHr: 190,
      );
      expect(kms.length, 4);
      expect(kms.first.speedMps, closeTo(3, 0.01));
      expect(kms.first.hr, 145);
    });

    test('heart rate outside 65-85% of max gives none', () {
      for (final hr in [120, 170]) {
        expect(
          Vo2Trend.eligibleKm(road('a', start, mps: 3, hr: hr), maxHr: 190),
          isEmpty,
        );
      }
    });

    test('a km with a pause in it is left out', () {
      final kms = Vo2Trend.eligibleKm(
        road('a', start, mps: 3, hr: 145, pauses: const [Span(500000, 520000)]),
        maxHr: 190,
      );
      expect(kms.length, 3);
    });

    test('a goal run stops counting at its goal', () {
      final run = road('a', start, mps: 3, hr: 145);
      List<TrendKm> to(SessionStep goal) =>
          Vo2Trend.eligibleKm(run, maxHr: 190, goal: goal);
      // 3 km goal: km 2 and 3. 12 minutes at 3 m/s is 2.16 km: km 2 only.
      expect(to(const SessionStep.workDistance(3000, rep: 1)).length, 2);
      expect(to(const SessionStep.work(12 * 60, rep: 1)).length, 1);
    });

    test('heat is taken out', () {
      final kms = Vo2Trend.eligibleKm(
        road('a', start, mps: 3, hr: 145),
        maxHr: 190,
        slowdown: 0.05,
      );
      expect(kms.first.speedMps, closeTo(3 / 0.95, 0.01));
    });
  });

  test('a recorded goal run counts up to its goal, re-tagged or not', () {
    final now = DateTime.utc(2026, 9, 20, 6);
    const id = '00000000-0000-4000-8000-0000000000aa';
    final hard = RunBundle(
      run: road(
        '00000000-0000-4000-8000-0000000000bb',
        now.subtract(const Duration(days: 30)),
        mps: 3.6,
        hr: 172,
      ),
    );
    final goal = road(
      id,
      now.subtract(const Duration(days: 2)),
      mps: 3,
      hr: 145,
      mode: RunMode.intervals,
      session: SessionSpec.goalDistance(3000, '3K'),
    );
    for (final sidecar in [
      null,
      RunSidecar(runId: id, runTypeOverride: RunMode.free),
    ]) {
      final back = Vo2Backtest.of(
        [hard, RunBundle(run: goal, sidecar: sidecar)],
        maxHr: 190,
        now: now,
      );
      // 5.4 km recorded, 3 km goal: km 2 and 3 only.
      expect(back.used, 1);
      expect(back.weeks.last.rolling!.recentKm, 2);
    }
  });

  test('thin heart rate overlap is noted', () {
    List<TrendRun> at(double hr) => [
      for (var i = 0; i < 4; i++)
        TrendRun(DateTime(2026, 9, 1 + i), [
          for (var k = 0; k < 5; k++) TrendKm(hr + k * 3, 2.8 + k * 0.06),
        ]),
    ];
    // 140-152 against 148-160: 4 bpm shared.
    final r = Vo2Trend.compare(at(140), at(148), vo2: 45);
    expect(r.hrOverlap, 4);
  });

  group('the line from the index', () {
    final now = DateTime.utc(2026, 9, 20, 6);
    var n = 0;
    LiveCandidate candidate(
      int daysAgo, {
      required double mps,
      required int hr,
      int version = RunDerived.currentVersion,
      bool onBelt = false,
    }) {
      final run = road(
        '00000000-0000-4000-9000-${(n++).toString().padLeft(12, '0')}',
        now.subtract(Duration(days: daysAgo)),
        mps: mps,
        hr: hr,
      );
      final efforts = <BestEffortDistance, BestEffort>{
        if (hr > 165)
          BestEffortDistance.k5: BestEffort(
            distance: BestEffortDistance.k5,
            elapsedMs: 1390000,
            startMs: 0,
            startOffsetM: 0,
            splitsMs: const [],
            avgHr: hr.toDouble(),
          ),
      };
      return LiveCandidate(
        BoardInput(
          runId: run.id,
          date: run.start,
          mode: RunMode.free,
          onBelt: onBelt,
          efforts: efforts,
        ),
        RunDerived(
          version: version,
          bestEfforts: RunBestEfforts(
            efforts: efforts,
            fromStartSplitsMs: const [],
          ),
          live: LiveFigures(trendSplits: Vo2Trend.keptSplits(run)),
        ),
      );
    }

    List<LiveCandidate> history() => [
      candidate(100, mps: 3.6, hr: 172),
      for (var i = 0; i < 4; i++)
        candidate(50 + i * 8, mps: 2.8 + i * 0.04, hr: 138 + i * 4),
      for (var i = 0; i < 4; i++)
        candidate(2 + i * 8, mps: 3.0 + i * 0.04, hr: 138 + i * 4),
    ];
    const hr = EffortHr(190);

    test('says up from the stored km', () {
      final r = Vo2Trend.latest(history(), now: now, hr: hr)!;
      expect((r.baseRuns, r.recentRuns), (4, 4));
      expect(
        Vo2Trend.line(r),
        matches(
          r'^Your steady runs suggest up about \d+ in the last 6 weeks\.$',
        ),
      );
    });

    test('no line without a max HR or while a run in range is stale', () {
      expect(Vo2Trend.latest(history(), now: now, hr: EffortHr.none), isNull);
      expect(
        Vo2Trend.latest(
          [...history(), candidate(5, mps: 3, hr: 145, version: 11)],
          now: now,
          hr: hr,
        ),
        isNull,
      );
    });

    test('a run with no usable GPS keeps no km', () {
      final fine = road('a', now, mps: 3, hr: 145);
      // The same run with no fixes: indoor.
      final blind = RunFile(
        id: 'b',
        device: 'test',
        app: 'test',
        start: fine.start,
        end: fine.end,
        tz: 'UTC',
        mode: RunMode.free,
        units: Units.km,
        laps: const [],
        pauses: const [],
        samples: [
          for (final s in fine.samples)
            Sample(tMs: s.tMs, distM: s.distM, hr: s.hr),
        ],
      );
      List<TrendSplit> kept(RunFile run) => RunDerived.of(
        run,
        const RunEngine().analyze(run, now: run.end),
      ).live.trendSplits;
      expect(kept(fine), isNotEmpty);
      expect(kept(blind), isEmpty);
    });

    test('belt runs are not read', () {
      expect(
        Vo2Trend.runOf(candidate(3, mps: 3, hr: 145, onBelt: true), maxHr: 190),
        isNull,
      );
    });

    test('the km survive the index round trip', () {
      final d = history()[1].derived;
      final back = RunDerived.fromJson(
        jsonDecode(jsonEncode(d.toJson())) as Map<String, Object?>,
      );
      expect(back.live.trendSplits.length, d.live.trendSplits.length);
      expect(back.live.trendSplits.first.hr, 138);
      expect(back.live.trendSplits.first.seconds, closeTo(357, 1));
    });

    test('wary readings give no line', () {
      TrendResult result({double overlap = 20, bool slower = false}) =>
          TrendResult(
            baseRuns: 4,
            baseKm: 20,
            recentRuns: 4,
            recentKm: 20,
            verdict: TrendVerdict.steady,
            change: 0.4,
            low: -1,
            high: 1,
            hrOverlap: overlap,
            slowerWithHr: slower,
          );
      expect(
        Vo2Trend.line(result()),
        'Your steady runs suggest no change in the last 6 weeks.',
      );
      expect(Vo2Trend.line(result(overlap: 6)), isNull);
      expect(Vo2Trend.line(result(slower: true)), isNull);
    });
  });

  group('weekly backtest', () {
    // A hard 30 minutes sets the baseline; four easy runs follow in its 42
    // days, then four faster ones at the same heart rate.
    final anchor = DateTime.utc(2026, 7, 1, 6);
    var n = 0;
    RunBundle at(int day, {required double mps, required int hr}) => RunBundle(
      run: road(
        '00000000-0000-4000-8000-${(n++).toString().padLeft(12, '0')}',
        anchor.add(Duration(days: day)),
        mps: mps,
        hr: hr,
      ),
    );

    final history = [
      at(0, mps: 3.6, hr: 172),
      for (var i = 0; i < 4; i++)
        at(5 + i * 8, mps: 2.8 + i * 0.04, hr: 138 + i * 2),
      for (var i = 0; i < 4; i++)
        at(50 + i * 8, mps: 3.0 + i * 0.04, hr: 138 + i * 2),
    ];
    final report = Vo2Backtest.of(
      history,
      maxHr: 190,
      now: anchor.add(const Duration(days: 80)),
    );

    test('says up once both periods have enough', () {
      final last = report.weeks.last;
      expect(last.result!.verdict, TrendVerdict.up);
      expect(last.result!.baseRuns, 4);
      expect(last.result!.recentRuns, 4);
      expect(report.runs, 9);
      expect(report.used, 8);
    });

    test('the rolling mode compares the last 42 days with the 42 before', () {
      final last = report.weeks.last;
      // Day 80: before = days 0 to 37 (the hard run gives no eligible km),
      // recent = days 38 to 80.
      expect(last.rolling!.baseRuns, 4);
      expect(last.rolling!.recentRuns, 4);
      expect(last.rolling!.verdict, TrendVerdict.up);
    });

    test('says nothing inside the baseline', () {
      expect(report.weeks.first.result, isNull);
    });

    test('reads as plain text with no decimals', () {
      final text = report.report();
      expect(text, contains(RegExp(r'Verdict +up about')));
      expect(text, contains('80% range'));
      expect(text, contains('| up about'));
      expect(text, contains('still inside the 42 days'));
      expect(text, isNot(matches(RegExp(r'\d\.\d'))));
    });
  });
}
