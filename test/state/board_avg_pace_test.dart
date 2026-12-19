import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/boards.dart';

/// A board's average pace: the time over the board's distance, in the
/// reader's unit, on whichever figure (True pace or Actual) ranks the board.
void main() {
  final d = DateTime.utc(2026, 9, 1);

  engine.Leaderboard board(
    String key,
    engine.BoardKind kind, {
    double? metres,
    bool trueRanked = true,
  }) => engine.Leaderboard.of(
    key,
    kind,
    [
      engine.BoardRun(
        runId: 'r1',
        date: d,
        metric: 2640, // 44:00 actual over 8 km = 5:30/km
        adjMetric: 2560, // 42:40 true = 5:20/km
      ),
    ],
    metres: metres,
    trueRanked: trueRanked,
  );

  test('8 km goal board: True pace reads the adjusted time', () {
    final b = board('goal:d8000', engine.BoardKind.goalDistance, metres: 8000);
    expect(Boards.avgPace(b, b.rankValue(b.pb!), Units.km), '5:20/km');
  });

  test('8 km goal board: Actual reads the clock time', () {
    final b = board(
      'goal:d8000',
      engine.BoardKind.goalDistance,
      metres: 8000,
      trueRanked: false,
    );
    expect(Boards.avgPace(b, b.rankValue(b.pb!), Units.km), '5:30/km');
  });

  test('miles: the same 8 km run reads per mile', () {
    final b = board(
      'goal:d8000',
      engine.BoardKind.goalDistance,
      metres: 8000,
      trueRanked: false,
    );
    expect(Boards.avgPace(b, b.rankValue(b.pb!), Units.mi), '8:51/mi');
  });

  test('standard distance and course boards carry a pace too', () {
    final be = board('be:5000', engine.BoardKind.bestEffort, metres: 5000);
    expect(Boards.avgPace(be, 1500, Units.km), '5:00/km');
    final pr = board('parkrun:x', engine.BoardKind.course, metres: 5000);
    expect(Boards.avgPace(pr, 1500, Units.km), '5:00/km');
  });

  test('pace agrees with the printed (floored) time', () {
    // 281.8 s prints 4:41, so 1 km reads 4:41/km, not a rounded 4:42.
    final b = board('be:1000', engine.BoardKind.bestEffort, metres: 1000);
    expect(Boards.avgPace(b, 281.8, Units.km), '4:41/km');
  });

  test('time-goal, interval and Cooper boards show none', () {
    final t = board('goal:t1800', engine.BoardKind.distanceInTime);
    expect(Boards.avgPace(t, 5400, Units.km), isNull);
    final i = board('i:4x4', engine.BoardKind.interval);
    expect(Boards.avgPace(i, 300, Units.km), isNull);
    final c = board('cooper', engine.BoardKind.cooper);
    expect(Boards.avgPace(c, 45, Units.km), isNull);
  });

  test('a time board with no distance shows none rather than throwing', () {
    final b = board('goal:d8000', engine.BoardKind.goalDistance);
    expect(Boards.avgPace(b, 2640, Units.km), isNull);
  });
}
