import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Goal and event targets are grounded in real runs (11-Dec): a Cooper test
/// VO2 is on Cooper's scale, not the VDOT race tables, and an old reading
/// never beats the runner's own recent efforts. Synthetic figures only.
void main() {
  final now = DateTime(2026, 9, 26, 9);
  DateTime daysAgo(int d) => now.subtract(Duration(days: d)).toLocal();
  const names = EventNames(parkrun: 'parkrun');

  LiveCandidate cooper(String id, int days, double vo2) => LiveCandidate(
    BoardInput(
      runId: id,
      date: daysAgo(days).toUtc(),
      mode: RunMode.cooper,
      comparisonKey: ComparisonKey.cooper,
      efforts: const {},
      cooperVo2: vo2,
      heatFraction: 0,
    ),
    const RunDerived(
      bestEfforts: RunBestEfforts(efforts: {}, fromStartSplitsMs: []),
    ),
  );

  // A 5K with no heart rate (the case the effort gate cannot judge).
  LiveCandidate fiveK(String id, int days, int seconds, {double? avgHr}) {
    final e = RunBestEfforts(
      efforts: {
        BestEffortDistance.k5: BestEffort(
          distance: BestEffortDistance.k5,
          elapsedMs: seconds * 1000,
          startMs: 0,
          startOffsetM: 0,
          splitsMs: const [],
          avgHr: avgHr,
        ),
      },
      fromStartSplitsMs: const [],
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: daysAgo(days).toUtc(),
        mode: RunMode.free,
        efforts: e.efforts,
        heatFraction: 0,
      ),
      RunDerived(bestEfforts: e),
    );
  }

  final goal8k = SessionSpec.goalDistance(8000, '8 km');
  // The fastest 5K, as run, carried to 8 km.
  final from5k = Predictor.riegel(1620, 5000, 8000, Predictor.exponent);

  group('a high Cooper then slower 5Ks', () {
    for (final (label, cooperDays) in [
      ('old Cooper', 70),
      ('fresh Cooper', 30),
    ]) {
      test('$label: the 8 km target comes from the 5Ks', () {
        final t = StartTarget.forSession(
          goal8k,
          runs: [
            cooper('c', cooperDays, 56.0),
            fiveK('a', 12, 1680),
            fiveK('b', 5, 1620),
          ],
          now: now,
          names: names,
          hr: EffortHr.none,
        )!;
        expect(t.liveTargetMs! / 1000, closeTo(from5k, 1.0));
        expect(t.sourceText, startsWith('5K on '));
        expect(t.line, contains('from your 5K'));
      });
    }

    test('the parkrun target comes from the 5Ks too', () {
      final t = StartTarget.forSession(
        SessionSpec.parkrun('parkrun'),
        runs: [cooper('c', 70, 56.0), fiveK('b', 5, 1620)],
        now: now,
        names: names,
        hr: EffortHr.none,
      )!;
      expect(t.liveTargetMs, 1620 * 1000);
    });
  });

  group('only an old Cooper to go on', () {
    test('its race time is read on the VDOT scale, not the Cooper one', () {
      // 56.0 by Cooper's formula is 3010 m in 12 minutes.
      final vdot = FitnessHero.vdot(56.0 * 44.73 + 504.9, 12 * 60000);
      expect(vdot, lessThan(50.0));
      final t = StartTarget.forSession(
        goal8k,
        runs: [cooper('c', 70, 56.0)],
        now: now,
        names: names,
        hr: EffortHr.none,
      )!;
      final pace = BlockPaces.race(vdot, 8000)!;
      expect(t.liveTargetMs! / 1000, closeTo(pace * 8, 2.0));
      // The server keeps a source of letters, digits, spaces and dots only.
      expect(t.sourceText, matches(RegExp(r'^[A-Za-z0-9 .]{1,40}$')));
      expect(t.line, contains('Cooper test'));
    });

    test('never meaningfully faster than a real effort near the distance', () {
      // A 5K well outside the 6-week window still caps the old Cooper.
      final t = StartTarget.forSession(
        goal8k,
        runs: [cooper('c', 70, 56.0), fiveK('old', 60, 1800)],
        now: now,
        names: names,
        hr: EffortHr.none,
      )!;
      final floor = Predictor.riegel(1800, 5000, 8000, Predictor.exponent);
      expect(t.liveTargetMs! / 1000, greaterThanOrEqualTo(floor * 0.98 - 1));
    });
  });

  test('a course PB is a real result: never capped by the guard', () {
    // Official 23:40 on the course; the GPS 5K of the same run says 25:00.
    final pb = fiveK('pb', 5, 1500);
    final course = LiveCandidate(
      BoardInput(
        runId: 'pb',
        date: pb.input.date,
        mode: RunMode.intervals,
        comparisonKey: 'parkrun:course',
        efforts: pb.input.efforts,
        heatFraction: 0,
        officialTimeMs: 1420000,
      ),
      pb.derived,
    );
    final t = StartTarget.forSession(
      SessionSpec.parkrun('parkrun'),
      runs: [course],
      now: now,
      names: names,
      hr: EffortHr.none,
      courseKey: 'parkrun:course',
    )!;
    expect(t.predicted, isFalse);
    expect(t.liveTargetMs, 1420000);
  });

  test('a jog by heart rate is never the target; an unjudged run is', () {
    const hr = EffortHr(190); // hard from an average of 161.5
    final jog = fiveK('jog', 3, 1500, avgHr: 120); // quicker, but a jog
    final unjudged = fiveK('nohr', 10, 1620); // no HR: the gate cannot judge
    final t = StartTarget.forSession(
      goal8k,
      runs: [jog, unjudged],
      now: now,
      names: names,
      hr: hr,
    )!;
    expect(t.liveTargetMs! / 1000, closeTo(from5k, 1.0));
    expect(
      StartTarget.forSession(
        goal8k,
        runs: [jog],
        now: now,
        names: names,
        hr: hr,
      ),
      isNull,
    );
  });

  test('paces read the best reading on the VDOT scale, not the headline', () {
    // Cooper 50.0 heads the VO2 tile; a hard 21:00 5K is the better race
    // reading (VDOT ~47.6 against the Cooper's ~42.6).
    final c = cooper('c', 3, 50.0);
    final hard = fiveK('hard', 5, 1260, avgHr: 172);
    const hr = EffortHr(190);
    final hero = FitnessHero.of([c, hard], now: now, hr: hr)!;
    expect(hero.vo2, 50.0);
    expect(hero.raceVdot, closeTo(FitnessHero.vdot(5000, 1260000), 1e-9));
    final paces = TargetPaces.of([c, hard], now: now, hr: hr)!;
    expect(paces.sourceLine, startsWith('From your 5K'));
  });

  test('Cooper display VO2 is unchanged; race paces use its VDOT', () {
    final hero = FitnessHero.of(
      [cooper('c', 3, 56.0)],
      now: now,
      hr: EffortHr.none,
    )!;
    expect(hero.vo2, 56.0);
    final paces = TargetPaces.of(
      [cooper('c', 3, 56.0)],
      now: now,
      hr: EffortHr.none,
    )!;
    final vdot = FitnessHero.vdot(56.0 * 44.73 + 504.9, 12 * 60000);
    expect(
      paces[PaceIntensity.threshold]!.trueSecPerKm,
      closeTo(BlockPaces.threshold(vdot)!, 0.5),
    );
  });
}
