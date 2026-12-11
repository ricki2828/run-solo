// The boards' "True pace | Actual" switch: the same runs, ranked by the
// chosen figure.
import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

void main() {
  final day = DateTime.utc(2026, 9, 1, 6);

  BoardRun run(String id, int n, double actual, double? adj) => BoardRun(
    runId: id,
    date: day.add(Duration(days: n)),
    metric: actual,
    adjMetric: adj,
  );

  TrailRunFacts trail(String id, int n, int movingMs, [double heat = 1]) =>
      TrailRunFacts(
        id: id,
        start: day.add(Duration(days: n)),
        movingMs: movingMs,
        distanceM: 5000,
        heatFactor: heat,
      );

  test('a board with a moved value offers both figures', () {
    final b = Leaderboard.of('be:5000', BoardKind.bestEffort, [
      run('hot', 0, 1500, 1410),
      run('cool', 1, 1450, 1450),
    ]);
    expect(b.hasTwins, isTrue);
  });

  test('factors that round away on screen offer no switch', () {
    // Clock figures floor to the second: 1500.4 and 1500.1 both read 25:00.
    final time = Leaderboard.of('be:5000', BoardKind.bestEffort, [
      run('a', 0, 1500.4, 1500.1),
    ]);
    // A pace rounds to the second: 244.2 and 243.8 both read 4:04.
    final pace = Leaderboard.of('4x4', BoardKind.interval, [
      run('b', 0, 244.2, 243.8),
    ]);
    // A distance reads to 10 m: 8001 m and 8003 m are both 8.00 km.
    final far = Leaderboard.of('t:1800', BoardKind.distanceInTime, [
      run('c', 0, 8001, 8003),
    ]);
    expect(time.hasTwins, isFalse);
    expect(pace.hasTwins, isFalse);
    expect(far.hasTwins, isFalse);
  });

  test('a flat, cool board and the Cooper board do not', () {
    final flat = Leaderboard.of('be:5000', BoardKind.bestEffort, [
      run('a', 0, 1500, 1500),
    ]);
    final cooper = Leaderboard.of('cooper', BoardKind.cooper, [
      run('b', 0, 47, 50),
    ]);
    expect(flat.hasTwins, isFalse);
    expect(cooper.hasTwins, isFalse);
  });

  test('a trail re-ranks on the actual pace', () {
    final hot = trail('hot', 0, 1500000, 0.94);
    final cool = trail('cool', 1, 1450000);
    final g = TrailGroup(key: 'trail:hot', name: 'Loop', runs: [hot, cool]);
    expect(g.hasTwins, isTrue);
    expect(g.timeMs(hot), 1410000);
    expect(g.timeMs(hot, actual: true), 1500000);
    expect(g.bestBy().id, 'hot');
    expect(g.bestBy(actual: true).id, 'cool');
  });

  test('a trail with no heat to take out has one figure', () {
    final g = TrailGroup(
      key: 'trail:a',
      name: 'Loop',
      runs: [trail('a', 0, 1500000), trail('b', 1, 1450000)],
    );
    expect(g.hasTwins, isFalse);
  });
}
