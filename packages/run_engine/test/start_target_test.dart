import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Phase 4 PD2: the Home ESTIMATED TIMES card and the Start target, both
/// from what the index holds (never a run file).
void main() {
  const names = EventNames(parkrun: 'parkrun');
  final now = DateTime(2026, 9, 26, 9);
  // Local noon on Sat 12 Sep, so toLocal() keeps the day in any zone the
  // test host uses.
  final sat12 = DateTime(2026, 9, 12, 12);

  BestEffort be(BestEffortDistance d, int seconds) => BestEffort(
    distance: d,
    elapsedMs: seconds * 1000,
    startMs: 0,
    startOffsetM: 0,
    splitsMs: const [],
    avgHr: 170,
  );

  LiveCandidate run(
    String id, {
    DateTime? date,
    RunMode mode = RunMode.free,
    String? key,
    Map<BestEffortDistance, BestEffort> efforts = const {},
    double? wholeM,
    int? wholeMs,
    double? heat,
    int? officialMs,
  }) {
    final e = RunBestEfforts(
      efforts: efforts,
      fromStartSplitsMs: const [400000, 800000, 1200000],
      wholeRunM: wholeM,
      wholeRunMs: wholeMs,
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: (date ?? sat12).toUtc(),
        mode: mode,
        comparisonKey: key,
        efforts: e.efforts,
        heatFraction: heat,
        officialTimeMs: officialMs,
      ),
      RunDerived(
        bestEfforts: e,
        live: const LiveFigures(kmHr: [172, 172, 172]),
      ),
    );
  }

  group('Home ESTIMATED TIMES', () {
    test('nothing yet: the empty line', () {
      final h = HomeEstimates.of(
        const [],
        now: now,
        names: names,
        hr: const EffortHr(190),
      );
      expect(h.rows, isEmpty);
      expect(h.message, 'Run 3 km or more to see your estimated times.');
    });

    test('nothing in 6 weeks: the latest reading, with its age', () {
      final h = HomeEstimates.of(
        [
          run(
            'old',
            date: now.subtract(const Duration(days: 57)),
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1500)},
          ),
        ],
        now: now,
        names: names,
        hr: const EffortHr(190),
      );
      expect(h.message, isNull);
      expect(h.rows.map((r) => r.label), ['5K', '10K']);
      expect(h.sourceLines.first, endsWith(', 8 weeks ago'));
    });

    test('a goal with nothing in 6 weeks targets from the latest reading', () {
      final t = StartTarget.forSession(
        SessionSpec.goalDistance(8000, '8 km'),
        runs: [
          run(
            'old',
            date: now.subtract(const Duration(days: 57)),
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1500)},
          ),
        ],
        now: now,
        names: names,
        hr: const EffortHr(190),
      )!;
      expect(t.line, endsWith(', 8 weeks ago'));
      expect(t.liveTargetMs, isNotNull);
    });

    test('5K and 10K rows from a 5K; source with the day', () {
      final h = HomeEstimates.of(
        [
          run(
            'a',
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1470)},
            heat: 0,
          ),
        ],
        now: now,
        names: names,
        hr: const EffortHr(190),
      );
      expect(h.message, isNull);
      expect(h.rows.map((r) => r.label), ['5K', '10K']);
      expect(h.rows.first.time, '24:30');
      expect(h.rows.first.semantics, 'Estimated 5K 24:30');
      // A 5K from a 5K: no band; the 10K from it has one.
      expect(h.rows.first.band, isNull);
      expect(h.rows.last.band, matches(RegExp(r'^\d+:\d\d to \d+:\d\d$')));
      // A flat, cool run is its own true pace: nothing to say.
      expect(h.sourceLines, ['From your 5K on Sat 12 Sep']);
      expect(carriesEstimateMarker(h.rows.first.semantics), isTrue);
    });

    test('a hot or hilly source reads at true pace and says so', () {
      for (final (heat, hills) in [(0.04, 1.0), (0.0, 0.95)]) {
        final h = HomeEstimates.of(
          [
            run(
              'a',
              efforts: {
                BestEffortDistance.k5: be(
                  BestEffortDistance.k5,
                  1470,
                ).withGrade(hills),
              },
              heat: heat,
            ),
          ],
          now: now,
          names: names,
          hr: const EffortHr(190),
        );
        // Quicker than the clock 24:30: hills and heat are taken out.
        expect(h.rows.first.time, isNot('24:30'));
        expect(h.sourceLines, ['From your 5K on Sat 12 Sep · flat, cool day']);
      }
    });

    test(
      'a continuous 4 km Free run counts (the whole run, from the index)',
      () {
        final h = HomeEstimates.of(
          [run('w', wholeM: 4000, wholeMs: 1200000)],
          now: now,
          names: names,
          hr: const EffortHr(190),
        );
        expect(h.rows, hasLength(2));
        expect(h.sourceLines.single, 'From your 4.0 km run on Sat 12 Sep');
      },
    );

    test('the event row once a course exists, with the injected name', () {
      final h = HomeEstimates.of(
        [
          run(
            'p',
            mode: RunMode.intervals,
            key: 'parkrun:albert',
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1470)},
          ),
        ],
        now: now,
        names: const EventNames(parkrun: '5K time trial'),
        includeEvent: true,
        hr: const EffortHr(190),
      );
      expect(h.rows.last.label, 'Your 5K time trial');
    });
  });

  group('Start target', () {
    final event = SessionSpec.parkrun('parkrun');

    test('the event: a fresh faster course PB leads; predicted is the '
        'switch', () {
      final t = StartTarget.forSession(
        event,
        runs: [
          run(
            'pb',
            date: DateTime(2026, 9, 19, 8),
            mode: RunMode.intervals,
            key: 'parkrun:albert',
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1500)},
            officialMs: 1452000,
          ),
        ],
        now: now,
        names: names,
        courseKey: 'parkrun:albert',
        hr: const EffortHr(190),
      )!;
      expect(t.line, 'Target 24:12 (your PB)');
      expect(t.predicted, isFalse);
      expect(t.liveDistanceM, 5000);
      expect(t.liveTargetMs, 1452000);
      expect(t.alternativeLine, 'Target 25:00 (predicted)');
      expect(t.alternative!.liveTargetMs, 1500000);
    });

    test('the event with no course: predicted only', () {
      final t = StartTarget.forSession(
        event,
        runs: [
          run(
            'a',
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1470)},
          ),
        ],
        now: now,
        names: names,
        hr: const EffortHr(190),
      )!;
      expect(t.line, 'Target 24:30 (predicted)');
      expect(t.alternativeLine, isNull);
    });

    test('the event target is the as-run effort, not a cool-day time', () {
      // A hot 24:30 5K (7% heat) is 22:47 on a cool day; the event is raced
      // in the day's conditions, so its target stays 24:30. Home's estimate
      // keeps the cool-day figure.
      final hot = run(
        'a',
        efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1470)},
        heat: 0.07,
      );
      final t = StartTarget.forSession(
        event,
        runs: [hot],
        now: now,
        names: names,
        hr: const EffortHr(190),
      )!;
      expect(t.line, 'Target 24:30 (predicted)');
      expect(t.liveTargetMs, 1470000);
      expect(
        HomeEstimates.of(
          [hot],
          now: now,
          names: names,
          includeEvent: true,
          hr: const EffortHr(190),
        ).rows.last.time,
        '22:47',
      );
    });

    test('a half goal: the wide-band estimate, a live target', () {
      final t = StartTarget.forSession(
        SessionSpec.goalDistance(21098, 'Half'),
        runs: [
          run(
            'a',
            efforts: {BestEffortDistance.k10: be(BestEffortDistance.k10, 2700)},
          ),
        ],
        now: now,
        names: names,
        hr: const EffortHr(190),
      )!;
      expect(
        t.line,
        'Target about 1:40:02 (1:38:33 to 1:40:47), estimate, '
        'from your 10K on 12 Sep',
      );
      expect(t.liveDistanceM, 21098);
      expect(t.liveTargetMs, closeTo(6002082, 1000));
    });

    test('beyond 10K with no 10 km run in 6 weeks: no target', () {
      final fiveK = [
        run(
          'a',
          efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1470)},
        ),
      ];
      for (final spec in [
        SessionSpec.goalDistance(21098, 'Half'),
        SessionSpec.goalTime(3600, '1 hour'),
      ]) {
        expect(
          StartTarget.forSession(
            spec,
            runs: fiveK,
            now: now,
            names: names,
            hr: const EffortHr(190),
          ),
          isNull,
        );
      }
    });

    test('27-Oct: an 8 km goal is not raced at a flat, cool-day time', () {
      // His 5K of 24:13 on a hot day (heat fraction 7%; the exact figure for
      // 26-Oct is inferred, not read) is 22:31 taken to a cool day, which
      // Riegel stretched to the 37:12 target he chased and missed by 12
      // minutes. The target must read the effort as run: 40:03.
      final hot = run(
        'k',
        mode: RunMode.free,
        efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1453)},
        heat: 0.07,
      );
      final spec = SessionSpec.goalDistance(8000, '8 km');
      final home = HomeEstimates.of(
        [hot],
        now: now,
        names: names,
        hr: const EffortHr(190),
      );
      expect(home.rows.first.time, '22:31'); // the cool-day estimate stays
      final t = StartTarget.forSession(
        spec,
        runs: [hot],
        now: now,
        names: names,
        hr: const EffortHr(190),
      )!;
      expect(t.line, 'Target 40:03 (predicted), from your 5K on 12 Sep');
      expect(t.liveTargetMs! / 1000, closeTo(2403, 1));
      // And never faster than Riegel of the fastest as-run effort.
      expect(
        t.liveTargetMs! / 1000,
        greaterThanOrEqualTo(1453 * 1.6536 * 0.999),
      );
    });

    test(
      'a goal run rebuilds its target from the runs before it, with its source',
      () {
        final before = run(
          'a',
          date: DateTime(2026, 9, 12, 12),
          efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1500)},
        );
        // The run itself and a later, faster run must never feed its target.
        final itself = run(
          'self',
          date: DateTime(2026, 9, 26, 6),
          efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1300)},
        );
        final later = run(
          'later',
          date: DateTime(2026, 9, 27, 6),
          efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1200)},
        );
        final spec = SessionSpec.goalDistance(8000, '8 km');
        final t = goalTargetAtStart(
          spec,
          runs: [before, itself, later],
          runId: 'self',
          start: DateTime(2026, 9, 26, 6).toUtc(),
          startLocal: DateTime(2026, 9, 26, 6),
          names: names,
          hr: const EffortHr(190),
        )!;
        expect(t.liveTargetMs! / 1000, closeTo(1500 * 1.6533, 2));
        expect(t.sourceText, '5K on 12 Sep');
        expect(
          goalTargetAtStart(
            SessionSpec.norwegian4x4(),
            runs: [before],
            runId: 'x',
            start: DateTime(2026, 9, 26).toUtc(),
            startLocal: DateTime(2026, 9, 26),
            names: names,
            hr: const EffortHr(190),
          ),
          isNull,
        );
      },
    );

    test('a time goal: a line, no live target', () {
      final t = StartTarget.forSession(
        SessionSpec.goalTime(1800, '30 min'),
        runs: [
          run(
            'a',
            efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1500)},
          ),
        ],
        now: now,
        names: names,
        hr: const EffortHr(190),
      )!;
      expect(t.line, 'Target 5.93 km (predicted), from your 5K on 12 Sep');
      expect(t.liveDistanceM, isNull);
      expect(t.liveTargetMs, isNull);
    });

    test('other sessions, or nothing to go on: no target', () {
      expect(
        StartTarget.forSession(
          SessionSpec.norwegian4x4(),
          runs: const [],
          now: now,
          names: names,
          hr: const EffortHr(190),
        ),
        isNull,
      );
      expect(
        StartTarget.forSession(
          event,
          runs: const [],
          now: now,
          names: names,
          hr: const EffortHr(190),
        ),
        isNull,
      );
    });
  });
}
