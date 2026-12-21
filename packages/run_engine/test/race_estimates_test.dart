import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 10, 4, 9);
  DateTime daysAgo(int d) => now.subtract(Duration(days: d)).toLocal();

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
    int days = 3,
    Map<BestEffortDistance, BestEffort> efforts = const {},
    double? wholeM,
    int? wholeMs,
  }) {
    final e = RunBestEfforts(
      efforts: efforts,
      fromStartSplitsMs: const [1200000, 2400000, 3600000],
      wholeRunM: wholeM,
      wholeRunMs: wholeMs,
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: daysAgo(days).toUtc(),
        mode: RunMode.free,
        efforts: e.efforts,
      ),
      RunDerived(
        bestEfforts: e,
        live: const LiveFigures(kmHr: [172, 172, 172]),
      ),
    );
  }

  final fiveK = run(
    'a',
    efforts: {BestEffortDistance.k5: be(BestEffortDistance.k5, 1470)},
  );

  test('no runs: no times, a reason on every row, no VO2, nothing to show', () {
    final r = RaceEstimates.of(const [], now: now, hr: const EffortHr(190));
    expect(r.isEmpty, isTrue);
    expect(r.rows.map((x) => x.label), ['5K', '10K', 'Half', 'Marathon']);
    expect(r.rows.every((x) => x.whyNot == RaceEstimates.shortWhyNot), isTrue);
    expect(r.homeLine, isNull);
  });

  test('no effort in 42 days: times and paces come from the latest one', () {
    LiveCandidate cooper(String id, int days, double vo2) => LiveCandidate(
      BoardInput(
        runId: id,
        date: daysAgo(days).toUtc(),
        mode: RunMode.cooper,
        comparisonKey: ComparisonKey.cooper,
        cooperVo2: vo2,
      ),
      const RunDerived(
        bestEfforts: RunBestEfforts(
          efforts: {},
          fromStartSplitsMs: [],
          wholeRunM: 2800,
          wholeRunMs: 720000,
        ),
        live: LiveFigures(kmHr: []),
      ),
    );
    final history = [cooper('best', 65, 50), cooper('last', 60, 45)];
    const hr = EffortHr(190);
    final r = RaceEstimates.of(history, now: now, hr: hr);
    expect(r.row('5K').time, isNotNull);
    expect(r.row('5K').source, endsWith(', 8 weeks ago'));
    expect(r.row('10K').hasTime, isTrue);
    expect(r.row('Half').hasTime, isFalse, reason: 'never ran 10 km');
    expect(r.row('Half').whyNot, RaceEstimates.longWhyNot);
    expect(r.vo2?.runId, 'last');
    final paces = TargetPaces.of(history, now: now, hr: hr)!;
    // On the VDOT scale: a Cooper figure is converted (11-Dec).
    expect(paces.vdot, closeTo(FitnessHero.cooperVdot(45), 1e-9));
    expect(paces.sourceLine, endsWith('8 weeks ago'));
  });

  test('AEROBIC and the VO2 card: same when old, a line when they differ', () {
    LiveCandidate cooper(String id, int days, double vo2) => LiveCandidate(
      BoardInput(
        runId: id,
        date: daysAgo(days).toUtc(),
        mode: RunMode.cooper,
        comparisonKey: ComparisonKey.cooper,
        cooperVo2: vo2,
      ),
      const RunDerived(
        bestEfforts: RunBestEfforts(
          efforts: {},
          fromStartSplitsMs: [],
          wholeRunM: 2800,
          wholeRunMs: 720000,
        ),
        live: LiveFigures(kmHr: []),
      ),
    );
    const hr = EffortHr(190);
    final old = [cooper('best', 65, 50), cooper('last', 60, 45)];
    final stale = IdentityScores.of(old, now: now, hr: hr);
    final card = RaceEstimates.of(old, now: now, hr: hr);
    expect(stale[IdentityLane.aerobic]!.vdot, 45);
    expect(card.vo2!.vo2, 45);
    expect(card.aerobicNote, isNull);

    final recent = [cooper('best', 10, 50), cooper('last', 5, 45)];
    final fresh = IdentityScores.of(recent, now: now, hr: hr);
    final both = RaceEstimates.of(recent, now: now, hr: hr);
    expect(fresh[IdentityLane.aerobic]!.vdot, 50);
    expect(both.vo2!.vo2, 45);
    expect(both.aerobicNote, RaceEstimates.aerobicBestLine);
  });

  test('a 5K gives 5K and 10K, says why there is no half or marathon', () {
    final r = RaceEstimates.of([fiveK], now: now, hr: const EffortHr(190));
    expect(r.row('5K').time, '24:30');
    expect(r.row('10K').hasTime, isTrue);
    expect(r.row('Half').whyNot, RaceEstimates.longWhyNot);
    expect(r.row('Marathon').whyNot, RaceEstimates.longWhyNot);
    expect(r.vo2, isNotNull);
    expect(r.homeLine, isNull);
  });

  test('a 12 km run unlocks half and marathon, on the goal exponents', () {
    final long = run('l', wholeM: 12000, wholeMs: 3600 * 1000);
    final r = RaceEstimates.of([long], now: now, hr: const EffortHr(190));
    final half = r.row('Half'), full = r.row('Marathon');
    expect(half.hasTime && full.hasTime, isTrue);
    final (e, _, _) = GoalTarget.exponentsFor(21097.5);
    expect(
      half.seconds,
      closeTo(Predictor.riegel(3600, 12000, 21097.5, e), 1e-6),
    );
    expect(full.seconds!, greaterThan(half.seconds! * 2));
    expect(half.range, contains(' to '));
    expect(r.homeLine, startsWith('Half '));
    expect(r.homeLine, contains('Marathon '));
  });

  // Replaced on purpose (3-Dec): an old long run used to leave half and
  // marathon blank. Once earned they now come from the latest reading.
  test('a stale long run still unlocks half and marathon', () {
    final old = run('o', days: 60, wholeM: 15000, wholeMs: 4500 * 1000);
    const hr = EffortHr(190);
    final withRecent = RaceEstimates.of([fiveK, old], now: now, hr: hr);
    expect(withRecent.row('Half').hasTime, isTrue);
    expect(withRecent.row('Marathon').hasTime, isTrue);
    expect(withRecent.row('Half').source, startsWith('From your 5K on '));
    final alone = RaceEstimates.of([old], now: now, hr: hr);
    expect(alone.row('Half').hasTime, isTrue);
    expect(alone.row('Half').source, endsWith(', 8 weeks ago'));
  });

  test('the method is in the detail view and says it is an estimate', () {
    expect(RaceEstimates.method.any(carriesEstimateMarker), isTrue);
  });
}
