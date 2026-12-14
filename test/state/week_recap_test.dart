import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/week_recap.dart';

/// A free run on [day] (local, UTC offset pinned to 0 so the date is the
/// date), [km] long at [secPerKm].
RunSummary run(String id, DateTime day, double km, double secPerKm) =>
    RunSummary(
      id: id,
      mode: RecordMode.free,
      start: day,
      durationMs: (km * secPerKm * 1000).round(),
      distanceM: km * 1000,
      laps: 0,
      utcOffsetMin: 0,
    );

// Monday 2 Nov 2026.
final monday = DateTime(2026, 11, 2);
DateTime at(int days, [int hour = 7]) => DateTime.utc(2026, 11, 2 + days, hour);

final at0 = DateTime.utc(2026, 11, 2, 7);

void main() {
  group('buildWeekRecap', () {
    final week = [
      run('a', at(0), 6.2, 302),
      run('b', at(2), 11.8, 281),
      run('c', at(4), 5.4, 295),
      run('d', at(5), 5.8, 286),
      // The week after: not this week's.
      run('next', at(7), 9, 300),
    ];

    test('km, runs, the day bars and the longest run', () {
      // The Friday before is last week's too.
      final r = buildWeekRecap([
        ...week,
        run('prev', at(-3), 8, 330),
      ], weekStart: monday)!;
      expect(r.runs, 4);
      expect(r.km, closeTo(29.2, 1e-9));
      expect(r.dailyKm, [6.2, 0, 11.8, 0, 5.4, 5.8, 0]);
      expect(r.longest!.id, 'b');
      expect(r.longest!.km, closeTo(11.8, 1e-9));
    });

    test('paces are per run, oldest first; the average is time over km', () {
      final r = buildWeekRecap(week, weekStart: monday)!;
      expect(r.paces, [302, 281, 295, 286]);
      final secs = 6.2 * 302 + 11.8 * 281 + 5.4 * 295 + 5.8 * 286;
      expect(r.avgPace, closeTo(secs / 29.2, 1e-6));
    });

    test('a run under 1 km counts for km but has no pace', () {
      final r = buildWeekRecap([
        run('a', at(1), 0.6, 400),
        run('b', at(3), 5, 300),
      ], weekStart: monday)!;
      expect(r.runs, 2);
      expect(r.km, closeTo(5.6, 1e-9));
      expect(r.paces, [300]);
    });

    test('no run in the week is no recap', () {
      expect(
        buildWeekRecap([run('p', at(-3), 8, 330)], weekStart: monday),
        isNull,
      );
      expect(buildWeekRecap([], weekStart: monday), isNull);
    });

    test('usual km only with an ok comparison; the percent follows it', () {
      expect(buildWeekRecap(week, weekStart: monday)!.usualKm, isNull);
      expect(
        buildWeekRecap(
          week,
          weekStart: monday,
          compare: const engine.LoadCompare(
            state: engine.LoadCompareState.firstWeeks,
            usualKm: 26,
          ),
        )!.usualKm,
        isNull,
      );
      final r = buildWeekRecap(
        week,
        weekStart: monday,
        compare: const engine.LoadCompare(
          state: engine.LoadCompareState.ok,
          usualKm: 26,
        ),
      )!;
      expect(r.usualKm, 26);
      expect(r.pctVsUsual, 12);
    });

    test(
      'level with the usual is within 0.05 km, one rule for both slides',
      () {
        WeekRecap at(double km) => buildWeekRecap(
          [run('a', at0, km, 300)],
          weekStart: monday,
          compare: const engine.LoadCompare(
            state: engine.LoadCompareState.ok,
            usualKm: 30,
          ),
        )!;
        expect(at(30.02).levelWithUsual, isTrue);
        expect(at(30.1).levelWithUsual, isFalse);
        expect(at(30.1).pctVsUsual, 0);
      },
    );

    test('usual pace needs 3 runs in the 4 weeks before', () {
      final before = [run('p1', at(-3), 8, 330), run('p2', at(-10), 8, 330)];
      expect(
        buildWeekRecap([...week, ...before], weekStart: monday)!.usualPace,
        isNull,
      );
      final r = buildWeekRecap([
        ...week,
        ...before,
        run('p3', at(-17), 8, 330),
        // Older than 4 weeks: not part of the usual.
        run('old', at(-40), 8, 200),
      ], weekStart: monday)!;
      expect(r.usualPace, closeTo(330, 1e-6));
    });
  });
}
