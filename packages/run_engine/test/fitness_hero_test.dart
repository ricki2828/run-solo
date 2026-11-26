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
      fromStartSplitsMs: const [],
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
    expect(FitnessHero.of(const [], now: now), isNull);
    final stale = run('s', date: daysAgo(60), cooperVo2: 50);
    expect(FitnessHero.of([stale], now: now), isNull);
  });

  test('a Cooper test sets the headline at its prime figure', () {
    final test = run(
      't',
      key: ComparisonKey.cooper,
      mode: RunMode.cooper,
      cooperVo2: 50.0,
      cooperVo2Adj: 51.5,
    );
    final hero = FitnessHero.of([test], now: now)!;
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
    final hero = FitnessHero.of([test, fast], now: now)!;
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
    final hero = FitnessHero.of([oldTest, newTest], now: now)!;
    expect(hero.deltaVs6wks, closeTo(1.5, 0.001));
    // Without a prior-window observation there is no delta.
    expect(FitnessHero.of([newTest], now: now)!.deltaVs6wks, isNull);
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
    final hero = FitnessHero.of([a, b, c, outside], now: now)!;
    expect(hero.spark, [48.0, 49.0, 51.5]);
  });

  group('effort gate: easy runs do not set VO2', () {
    const maxHr = 190.0; // hard = average HR of 161.5 or more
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
      expect(FitnessHero.of([easy], now: now, maxHr: maxHr), isNull);
      final hard = fiveK('hard', 3, 24 * 60 + 30, hr: 170);
      final hero = FitnessHero.of([hard], now: now, maxHr: maxHr)!;
      expect(hero.sourceLabel, '5K');
      expect(hero.vo2, closeTo(39.2, 0.3));
      // The cut-off is 85% of max HR.
      expect(
        FitnessHero.of([fiveK('a', 3, 1470, hr: 161)], now: now, maxHr: maxHr),
        isNull,
      );
      expect(
        FitnessHero.of([fiveK('b', 3, 1470, hr: 162)], now: now, maxHr: maxHr),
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
          maxHr: maxHr,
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
          maxHr: maxHr,
        ),
        isNull,
      );
    });

    test('no HR: counts within 3.0 of the best qualifying reading', () {
      final test = cooper('t', 10, 40.0);
      final near = fiveK('near', 3, 24 * 60 + 30); // 39.2
      final far = fiveK('far', 2, 30 * 60); // about 31
      expect(FitnessHero.vdot(5000, 30 * 60000), lessThan(37.0));
      final hero = FitnessHero.of([test, near, far], now: now, maxHr: maxHr)!;
      expect(hero.spark, [40.0, closeTo(39.2, 0.3)]);
      // Raising works too: a faster no-HR run lifts the headline.
      final fast = fiveK('fast', 1, 22 * 60);
      expect(
        FitnessHero.of([test, fast], now: now, maxHr: maxHr)!.vo2,
        greaterThan(40.0),
      );
    });

    test('no HR and nothing to compare with: does not count', () {
      expect(
        FitnessHero.of([fiveK('a', 3, 1470)], now: now, maxHr: maxHr),
        isNull,
      );
      // A reference older than 42 days before the run does not count.
      expect(
        FitnessHero.of(
          [cooper('old', 45, 40.0), fiveK('a', 1, 1470)],
          now: now,
          maxHr: maxHr,
        ),
        isNull,
      );
      // Another no-HR run is not a reference.
      expect(
        FitnessHero.of(
          [fiveK('a', 3, 1470), fiveK('b', 2, 1470)],
          now: now,
          maxHr: maxHr,
        ),
        isNull,
      );
    });

    test('a past run is judged on what came before it', () {
      final early = fiveK('early', 20, 1470);
      final later = fiveK('later', 3, 1470, hr: 175);
      final hero = FitnessHero.of([early, later], now: now, maxHr: maxHr)!;
      expect(hero.spark, hasLength(1));
    });

    test('Cooper is unaffected by the gate, with or without a max HR', () {
      final t = cooper('t', 3, 47.0);
      expect(FitnessHero.of([t], now: now, maxHr: maxHr)!.vo2, 47.0);
      expect(FitnessHero.of([t], now: now)!.vo2, 47.0);
    });

    test('easy runs leave the headline: only a Cooper or hard run stays', () {
      final old = fiveK('old', 40, 1470, hr: 175);
      final easy = fiveK('easy', 3, 33 * 60, hr: 135);
      // The hard run is the headline until it leaves the 42-day window;
      // the easy run never replaces it, so the hero then falls to null
      // (the baseline prompt) rather than showing an easy reading.
      expect(FitnessHero.of([old, easy], now: now, maxHr: maxHr)!.runId, 'old');
      expect(
        FitnessHero.of(
          [old, easy],
          now: now.add(const Duration(days: 10)),
          maxHr: maxHr,
        ),
        isNull,
      );
    });

    test('easyRunIds lists runs whose readings all failed the gate', () {
      final easy = fiveK('easy', 3, 1800, hr: 140);
      final hard = fiveK('hard', 4, 1470, hr: 175);
      final t = cooper('t', 5, 45.0);
      expect(FitnessHero.easyRunIds([easy, hard, t], maxHr: maxHr), {'easy'});
    });

    test('race estimates use only hard efforts', () {
      final easy = fiveK('easy', 3, 30 * 60, hr: 140);
      final hard = fiveK('hard', 5, 24 * 60 + 30, hr: 172);
      final onlyEasy = RaceEstimates.of([easy], now: now, maxHr: maxHr);
      expect(onlyEasy.row('5K').hasTime, isFalse);
      expect(onlyEasy.vo2, isNull);
      final both = RaceEstimates.of([easy, hard], now: now, maxHr: maxHr);
      expect(both.row('5K').time, '24:30');
    });
  });
}
