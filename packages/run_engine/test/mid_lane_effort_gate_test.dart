import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// 5K/10K standing (IdentityLane.mid) counts hard efforts only: an easy or
/// eased 5K jog never populates it.
void main() {
  final now = DateTime(2026, 12, 19, 12);
  const hr = EffortHr(190);

  LiveCandidate run(
    String id, {
    required double avgHr,
    RunMode mode = RunMode.free,
    String? key,
    bool eased = false,
    int daysAgo = 2,
    int seconds = 1500,
  }) {
    final e = BestEffort(
      distance: BestEffortDistance.k5,
      elapsedMs: seconds * 1000,
      startMs: 0,
      startOffsetM: 0,
      splitsMs: const [],
      avgHr: avgHr,
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: now.subtract(Duration(days: daysAgo)),
        mode: mode,
        comparisonKey: key,
        efforts: {BestEffortDistance.k5: e},
        goalEased: eased,
      ),
      RunDerived(
        bestEfforts: RunBestEfforts(
          efforts: {BestEffortDistance.k5: e},
          fromStartSplitsMs: const [],
        ),
        live: LiveFigures.none,
      ),
    );
  }

  test('an easy-HR 5K jog does not set the 5K standing', () {
    final s = IdentityScores.of([run('jog', avgHr: 130)], now: now, hr: hr);
    expect(s[IdentityLane.mid], isNull);
  });

  test('a hard-HR 5K sets it', () {
    final s = IdentityScores.of([run('hard', avgHr: 172)], now: now, hr: hr);
    expect(s[IdentityLane.mid]!.runId, 'hard');
    expect(s[IdentityLane.mid]!.source, '5K');
  });

  test('an eased goal 5K never sets it, even at a high HR', () {
    final s = IdentityScores.of(
      [
        run(
          'eased',
          avgHr: 172,
          mode: RunMode.intervals,
          key: '${ComparisonKey.goalPrefix}5000',
          eased: true,
        ),
      ],
      now: now,
      hr: hr,
    );
    expect(s[IdentityLane.mid], isNull);
  });

  test('an easy jog beside a hard 5K never replaces it', () {
    final s = IdentityScores.of(
      [
        run('hard', avgHr: 172, daysAgo: 10, seconds: 1400),
        run('jog', avgHr: 130, daysAgo: 1, seconds: 1900),
      ],
      now: now,
      hr: hr,
    );
    expect(s[IdentityLane.mid]!.runId, 'hard');
  });

  test('an eased goal run offers no VO2 reading either', () {
    final eased = run(
      'eased',
      avgHr: 172,
      mode: RunMode.intervals,
      key: '${ComparisonKey.goalPrefix}5000',
      eased: true,
    );
    expect(FitnessHero.qualifyingInputs([eased], hr: hr), isEmpty);
  });
}
