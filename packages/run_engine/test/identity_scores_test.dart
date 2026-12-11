import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 9, 29, 12);
  BestEffort best(BestEffortDistance d, int seconds) => BestEffort(
    distance: d,
    elapsedMs: seconds * 1000,
    startMs: 0,
    startOffsetM: 0,
    splitsMs: const [],
    avgHr: 170,
  );
  LiveCandidate run(
    String id, {
    RunMode mode = RunMode.free,
    String? key,
    bool clean = false,
    double? pace,
    double? vo2,
    double? heat,
    int daysAgo = 1,
    Map<BestEffortDistance, BestEffort> bests = const {},
    double? wholeM,
    int? wholeMs,
    double? trailM,
    int? trailMs,
    double grade = 1,
    double effortGrade = 1,
  }) {
    final efforts = RunBestEfforts(
      efforts: {
        for (final e in bests.entries) e.key: e.value.withGrade(effortGrade),
      },
      fromStartSplitsMs: const [],
      wholeRunM: wholeM,
      wholeRunMs: wholeMs,
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: now.subtract(Duration(days: daysAgo)),
        mode: mode,
        comparisonKey: key,
        verdictGrade: clean,
        headlineSecPerKm: pace,
        cooperVo2: vo2,
        heatFraction: heat,
        efforts: efforts.efforts,
        trailDistanceM: trailM,
        trailMovingMs: trailMs,
        gradeFactor: grade,
      ),
      RunDerived(
        bestEfforts: efforts,
        live: trailM == null
            ? LiveFigures.none
            : LiveFigures(wholeHr: [HrSpan(172, trailMs ?? 0)]),
      ),
    );
  }

  test('all lanes locked with no run evidence', () {
    expect(IdentityScores.of([], now: now, hr: const EffortHr(190)), isEmpty);
    expect(IdentityScores.displayScore(-100), 0);
    expect(IdentityScores.displayScore(500), 99);
  });

  test('aerobic uses the very same hero observation and run', () {
    final cooper = run(
      'cooper',
      mode: RunMode.cooper,
      key: ComparisonKey.cooper,
      vo2: 51.5,
    );
    final hero = FitnessHero.of([cooper], now: now, hr: const EffortHr(190))!;
    final score = IdentityScores.of(
      [cooper],
      now: now,
      hero: hero,
      hr: const EffortHr(190),
    );
    expect(score[IdentityLane.aerobic]!.runId, hero.runId);
    expect(
      score[IdentityLane.aerobic]!.score,
      IdentityScores.displayScore(hero.vo2),
    );
    expect(score[IdentityLane.speed], isNull);
  });

  test('speed requires clean intervals; best 1K and 4x4 are scored', () {
    final noisy = run(
      'noisy',
      mode: RunMode.intervals,
      key: ComparisonKey.norwegian4x4,
      pace: 220,
      bests: {BestEffortDistance.km1: best(BestEffortDistance.km1, 220)},
    );
    final clean = run(
      'clean',
      mode: RunMode.intervals,
      key: ComparisonKey.norwegian4x4,
      clean: true,
      pace: 280,
      bests: {BestEffortDistance.km1: best(BestEffortDistance.km1, 275)},
    );
    final scores = IdentityScores.of(
      [noisy, clean],
      now: now,
      hr: const EffortHr(190),
    );
    expect(scores[IdentityLane.speed]!.runId, 'clean');
    expect(scores[IdentityLane.speed]!.score, inInclusiveRange(0, 99));
  });

  test('mid unlocks on 5K, not a 1K, and heat improves its evidence', () {
    final short = run(
      'short',
      bests: {BestEffortDistance.km1: best(BestEffortDistance.km1, 240)},
    );
    expect(
      IdentityScores.of(
        [short],
        now: now,
        hr: const EffortHr(190),
      )[IdentityLane.mid],
      isNull,
    );
    final five = run(
      'five',
      heat: 0.04,
      bests: {BestEffortDistance.k5: best(BestEffortDistance.k5, 1500)},
    );
    final cool = run(
      'cool',
      bests: {BestEffortDistance.k5: best(BestEffortDistance.k5, 1500)},
    );
    final score = IdentityScores.of(
      [five, cool],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.mid]!;
    expect(score.runId, 'five');
    expect(score.boardKey, BestEffortDistance.k5.key);
  });

  test('a clean 5K inside an INT run without eligible reps unlocks MID', () {
    final candidate = run(
      'int-8k',
      mode: RunMode.intervals,
      bests: {BestEffortDistance.k5: best(BestEffortDistance.k5, 1720)},
    );
    final score = IdentityScores.of(
      [candidate],
      now: now,
      hr: const EffortHr(190),
    );
    expect(score[IdentityLane.mid]?.runId, 'int-8k');
    expect(score[IdentityLane.speed], isNull);
  });

  test('long stays locked until a continuous 15K+ free run', () {
    final short = run('short', wholeM: 14999, wholeMs: 70 * 60000);
    expect(
      IdentityScores.of(
        [short],
        now: now,
        hr: const EffortHr(190),
      )[IdentityLane.long],
      isNull,
    );
    final long = run('long', wholeM: 16000, wholeMs: 80 * 60000);
    final score = IdentityScores.of(
      [long],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.long]!;
    expect(score.runId, 'long');
    expect(score.source, '15K+ run');
  });

  // 3-Dec bug: lanes locked again once their last run left the six-week
  // window. Synthetic values; dates and run types follow the real history.
  test('a lane with only old evidence keeps it instead of locking', () {
    final morning = DateTime(2026, 12, 3, 8);
    int ago(int month, int day) =>
        now.difference(DateTime(2026, month, day, 12)).inDays;
    LiveCandidate fourByFour(String id, int month, int day, double pace) => run(
      id,
      mode: RunMode.intervals,
      key: ComparisonKey.norwegian4x4,
      clean: true,
      pace: pace,
      daysAgo: ago(month, day),
    );
    final history = [
      fourByFour('sep25', 9, 25, 300),
      run(
        'cooper',
        mode: RunMode.cooper,
        key: ComparisonKey.cooper,
        vo2: 45,
        daysAgo: ago(9, 27),
      ),
      fourByFour('sep28', 9, 28, 295),
      fourByFour('sep29', 9, 29, 298),
      fourByFour('oct17', 10, 17, 290),
      // A clean 400s session sets no 1K, mile or 4x4 pace.
      run('nov23', mode: RunMode.intervals, clean: true, daysAgo: ago(11, 23)),
    ];
    final scores = IdentityScores.of(
      history,
      now: morning,
      hr: const EffortHr(190),
    );
    expect(scores[IdentityLane.speed]?.runId, 'oct17');
    expect(scores[IdentityLane.aerobic]?.runId, 'cooper');
    expect(scores[IdentityLane.speed]?.changeVs6Weeks, isNull);
    expect(scores[IdentityLane.speed]?.stale, isTrue);
    expect(scores[IdentityLane.aerobic]?.stale, isTrue);
    expect(scores[IdentityLane.mid], isNull, reason: 'never any 5K');
    expect(scores[IdentityLane.long], isNull, reason: 'never any 15K');
    // 47 days old is one week past the window; 67 days is four.
    expect(scores[IdentityLane.speed]?.uncertaintyPct, 2);
    expect(scores[IdentityLane.aerobic]?.uncertaintyPct, 8);
    // Paces and VO2 read the same aged figure.
    final paces = TargetPaces.of(
      history,
      now: morning,
      hr: const EffortHr(190),
    );
    expect(paces?.vdot, scores[IdentityLane.aerobic]!.paceVdot);
    final estimates = RaceEstimates.of(
      history,
      now: morning,
      hr: const EffortHr(190),
    );
    expect(estimates.vo2?.stale, isTrue);
    expect(estimates.vo2Text, 'VO2 max 45.0 (rough)');
    expect(estimates.vo2Age, '9 weeks ago');
    // VO2 is Home's tile now, not part of the times line.
    expect(estimates.homeLine ?? '', isNot(contains('VO2')));
  });

  test('uncertainty widens with age and is capped', () {
    final at = DateTime(2026, 12, 3);
    int pct(int days) {
      final measured = at.subtract(Duration(days: days));
      return IdentityScore.uncertaintyAt(measured, at);
    }

    expect(pct(43), 2);
    expect(pct(50), 4);
    expect(pct(400), 20);
  });

  test('six-week comparison uses prior-window best and ignores stale runs', () {
    final prior = run(
      'prior',
      daysAgo: 50,
      bests: {BestEffortDistance.k5: best(BestEffortDistance.k5, 1600)},
    );
    final current = run(
      'current',
      daysAgo: 2,
      bests: {BestEffortDistance.k5: best(BestEffortDistance.k5, 1500)},
    );
    final score = IdentityScores.of(
      [prior, current],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.mid]!;
    expect(score.changeVs6Weeks, greaterThan(0));
    // Alone, the old run is kept as a rough reading, with no change to show.
    final old = IdentityScores.of(
      [prior],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.mid]!;
    expect(old.stale, isTrue);
    expect(old.changeVs6Weeks, isNull);
  });

  group('scores move with true pace, not with flat cool runs', () {
    LiveCandidate fiveK({double? heat, double hills = 1}) => run(
      'five',
      heat: heat,
      effortGrade: hills,
      bests: {BestEffortDistance.k5: best(BestEffortDistance.k5, 1500)},
    );
    double mid(LiveCandidate c) => IdentityScores.of(
      [c],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.mid]!.vdot;

    test('a flat, cool 5K scores exactly its clock time', () {
      expect(mid(fiveK(heat: 0)), FitnessHero.vdot(5000, 1500000));
      expect(mid(fiveK()), FitnessHero.vdot(5000, 1500000));
    });

    test('a hot 5K scores better than the same time on a cool day', () {
      final hot = mid(fiveK(heat: 0.06));
      expect(hot, greaterThan(mid(fiveK(heat: 0))));
      expect(
        hot,
        closeTo(FitnessHero.vdot(5000, (1500000 * 0.94).round()), 1e-9),
      );
    });

    test('a hilly 5K scores better than the same time on the flat', () {
      final hilly = mid(fiveK(hills: 0.9));
      expect(hilly, greaterThan(mid(fiveK())));
      expect(
        hilly,
        closeTo(FitnessHero.vdot(5000, (1500000 * 0.9).round()), 1e-9),
      );
    });

    test('hills and heat multiply, and SPEED reads the work pace hills', () {
      final both = mid(fiveK(heat: 0.05, hills: 0.9));
      expect(
        both,
        closeTo(FitnessHero.vdot(5000, (1500000 * 0.95 * 0.9).round()), 1e-9),
      );
      final session = LiveCandidate(
        BoardInput(
          runId: 'x',
          date: now.subtract(const Duration(days: 1)),
          mode: RunMode.intervals,
          comparisonKey: ComparisonKey.norwegian4x4,
          verdictGrade: true,
          headlineSecPerKm: 280,
          heatFraction: 0.04,
          headlineGradeFactor: 0.9,
        ),
        const RunDerived(bestEfforts: RunBestEfforts.none),
      );
      final speed = IdentityScores.of(
        [session],
        now: now,
        hr: const EffortHr(190),
      )[IdentityLane.speed]!;
      expect(
        speed.vdot,
        closeTo(FitnessHero.vdot(1000, (280000 * 0.96 * 0.9).round()), 1e-9),
      );
    });
  });

  group('trail runs count at their true pace', () {
    // A flat road 16 km at 6:00/km: the LONG reading before trail existed.
    final road = run(
      'road',
      wholeM: 16000,
      wholeMs: 16 * 360 * 1000,
      daysAgo: 3,
    );
    // A slow, hilly 15.5 km: 7:20/km on the clock, hills worth far more than
    // the scoring cap (20%), so it counts at 5:52/km.
    final hilly = run(
      'hilly',
      mode: RunMode.trail,
      trailM: 15500,
      trailMs: (15.5 * 440 * 1000).round(),
      grade: 0.7,
      daysAgo: 1,
    );

    test('a slow hilly 15K lifts LONG fairly, at its true pace', () {
      final withoutTrail = IdentityScores.of(
        [road],
        now: now,
        hr: const EffortHr(190),
      );
      final withTrail = IdentityScores.of(
        [road, hilly],
        now: now,
        hr: const EffortHr(190),
      );
      expect(withoutTrail[IdentityLane.long]!.source, '15K+ run');
      expect(withTrail[IdentityLane.long]!.runId, 'hilly');
      expect(withTrail[IdentityLane.long]!.source, TrailScore.longSource);
      expect(
        withTrail[IdentityLane.long]!.vdot,
        closeTo(FitnessHero.vdot(15500, (15.5 * 352 * 1000).round()), 1e-9),
      );
      expect(
        withTrail[IdentityLane.long]!.score,
        greaterThan(withoutTrail[IdentityLane.long]!.score),
      );
      // The clock pace alone (7:20/km) would have scored far lower.
      expect(
        FitnessHero.vdot(15500, (15.5 * 440 * 1000).round()),
        lessThan(withoutTrail[IdentityLane.long]!.vdot),
      );
    });

    test('a flat road run is unchanged by trail runs that do not count', () {
      // No scoring time: a trail run too short to count.
      final nothing = run('flat-trail', mode: RunMode.trail, daysAgo: 1);
      final alone = IdentityScores.of(
        [road],
        now: now,
        hr: const EffortHr(190),
      );
      final mixed = IdentityScores.of(
        [road, nothing],
        now: now,
        hr: const EffortHr(190),
      );
      for (final lane in IdentityLane.values) {
        expect(mixed[lane]?.score, alone[lane]?.score, reason: '$lane');
        expect(mixed[lane]?.runId, alone[lane]?.runId, reason: '$lane');
      }
    });

    test(
      'a trail run sets no AEROBIC (VO2) or SPEED; with no 5K window it sets '
      'no MID',
      () {
        final scores = IdentityScores.of(
          [hilly],
          now: now,
          hr: const EffortHr(190),
        );
        expect(scores[IdentityLane.speed], isNull);
        expect(scores[IdentityLane.mid], isNull);
        expect(scores[IdentityLane.aerobic], isNull);
        expect(scores[IdentityLane.long]!.source, TrailScore.longSource);
      },
    );

    test('under 15 km feeds neither AEROBIC nor LONG', () {
      final short = run(
        'short',
        mode: RunMode.trail,
        trailM: 9000,
        trailMs: 9 * 340 * 1000,
      );
      final scores = IdentityScores.of(
        [short],
        now: now,
        hr: const EffortHr(190),
      );
      expect(scores[IdentityLane.aerobic], isNull);
      expect(scores[IdentityLane.long], isNull);
    });
  });

  group('MID: trail runs count at their hill-adjusted pace', () {
    // A 5K trail window: 33:20 on the clock, hills worth 20% (0.8).
    Map<BestEffortDistance, BestEffort> k5(int seconds) => {
      BestEffortDistance.k5: best(BestEffortDistance.k5, seconds),
    };

    test('a hilly trail 5K scores at its true pace, like LONG does', () {
      final trail = run(
        'trail5k',
        mode: RunMode.trail,
        bests: k5(2000),
        effortGrade: 0.8,
        trailM: 5200,
        trailMs: 2100 * 1000,
      );
      final mid = IdentityScores.of(
        [trail],
        now: now,
        hr: const EffortHr(190),
      )[IdentityLane.mid]!;
      expect(mid.runId, 'trail5k');
      expect(mid.source, '5K');
      expect(
        mid.vdot,
        closeTo(FitnessHero.vdot(5000, (2000 * 0.8 * 1000).round()), 1e-9),
      );
      // The clock pace alone would score far lower.
      expect(FitnessHero.vdot(5000, 2000 * 1000), lessThan(mid.vdot));
    });

    test('a flat road 5K of the same clock time beats nothing extra', () {
      final road = run('road5k', bests: k5(1700), daysAgo: 2);
      final trail = run(
        'trail5k',
        mode: RunMode.trail,
        bests: k5(2000),
        effortGrade: 0.8,
        trailM: 5200,
        trailMs: 2100 * 1000,
      );
      // 2000 s x 0.8 = 1600 s: the trail run is the faster reading.
      expect(
        IdentityScores.of(
          [road, trail],
          now: now,
          hr: const EffortHr(190),
        )[IdentityLane.mid]!.runId,
        'trail5k',
      );
    });

    test('a trail run with no barometer elevation does not count', () {
      final noBaro = run(
        'trail-nobaro',
        mode: RunMode.trail,
        bests: k5(1500),
        // trailMs null: TrailScore.movingMs found no barometer.
      );
      expect(
        IdentityScores.of(
          [noBaro],
          now: now,
          hr: const EffortHr(190),
        )[IdentityLane.mid],
        isNull,
      );
    });

    test('Cooper stays excluded from MID', () {
      final cooper = run(
        'cooper',
        mode: RunMode.cooper,
        key: ComparisonKey.cooper,
        vo2: 51.5,
        bests: k5(1400),
      );
      expect(
        IdentityScores.of(
          [cooper],
          now: now,
          hr: const EffortHr(190),
        )[IdentityLane.mid],
        isNull,
      );
    });

    test('a trail 5K feeds the 5K estimate at true pace, not LONG-only', () {
      final trail = run(
        'trail5k',
        mode: RunMode.trail,
        bests: k5(2000),
        effortGrade: 0.8,
        trailM: 5200,
        trailMs: 2100 * 1000,
      );
      final inputs = predictionInputsOf([trail]);
      expect(inputs, hasLength(1));
      expect(inputs.single.kind, PredictionSourceKind.bestEffort5k);
      expect(inputs.single.effectiveMs, closeTo(1600000, 1));
      final noBaro = run('nb', mode: RunMode.trail, bests: k5(2000));
      expect(predictionInputsOf([noBaro]), isEmpty);
    });
  });
}
