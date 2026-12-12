import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/state/live_context.dart';

import '../helpers.dart';

/// The race page's Then: Home's estimates as they were one window ago, from
/// the runs there were then. Synthetic runs only.
engine.LiveCandidate _fiveK(String id, int daysAgo, int ms) {
  final best = engine.RunBestEfforts(
    efforts: {
      engine.BestEffortDistance.k5: engine.BestEffort(
        distance: engine.BestEffortDistance.k5,
        elapsedMs: ms,
        startMs: 0,
        startOffsetM: 0,
        splitsMs: const [],
        avgHr: 170,
      ),
    },
    fromStartSplitsMs: const [],
  );
  return engine.LiveCandidate(
    engine.BoardInput(
      runId: id,
      date: testNow.subtract(Duration(days: daysAgo)),
      mode: engine.RunMode.free,
      efforts: best.efforts,
    ),
    engine.RunDerived(bestEfforts: best),
  );
}

void main() {
  final live = LiveContextSource.prepared([
    _fiveK('prior', 45, 1560000),
    _fiveK('best', 1, 1500000),
  ], now: now);

  test('as of then: only the runs before then', () {
    final then = live.homeEstimatesAsOf(
      testNow.subtract(const Duration(days: 42)),
    )!;
    final five = then.rows.firstWhere((r) => r.label == '5K');
    expect(five.time, '26:00');
    expect(five.sourceRunId, 'prior');
  });

  test('as of now: what Home shows now', () {
    final asOf = live.homeEstimatesAsOf(testNow)!;
    final current = live.homeEstimates()!;
    expect(
      [for (final r in asOf.rows) (r.label, r.time, r.sourceRunId, r.basis)],
      [for (final r in current.rows) (r.label, r.time, r.sourceRunId, r.basis)],
    );
    expect(asOf.rows.first.sourceRunId, 'best');
  });

  test('before any run: nothing to show', () {
    final none = live.homeEstimatesAsOf(
      testNow.subtract(const Duration(days: 60)),
    )!;
    expect(none.rows, isEmpty);
  });
}
