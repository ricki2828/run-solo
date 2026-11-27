import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/settings.dart';

/// The VO2 effort gate's HR yardsticks from settings (`effortHrOf`).
void main() {
  final now = DateTime(2026, 11, 26, 9);

  test('no typed max, no age: the default max is not the runner\'s', () {
    expect(effortHrOf(const AppSettings(), now), same(engine.EffortHr.none));
  });

  test('a typed max gives max HR and the default zone 4 floor', () {
    final hr = effortHrOf(const AppSettings(typedMaxHr: 190), now);
    expect(hr.maxHr, 190);
    expect(hr.zone4Bpm, closeTo(152, 0.001));
  });

  test('an age gives 220 minus age', () {
    final hr = effortHrOf(AppSettings(birthYear: now.year - 40), now);
    expect(hr.maxHr, 180);
  });

  test('custom zones: the runner\'s own zone 4 floor', () {
    final hr = effortHrOf(
      const AppSettings(
        typedMaxHr: 190,
        hrZoneMethod: engine.HrZoneMethod.custom,
        customZones: [100, 120, 135, 150, 170],
      ),
      now,
    );
    expect(hr.zone4Bpm, 150);
  });

  test('the live source reads the yardsticks live: gate note per run', () {
    engine.LiveCandidate run(String id, double hr) {
      final e = engine.RunBestEfforts(
        efforts: {
          engine.BestEffortDistance.k5: engine.BestEffort(
            distance: engine.BestEffortDistance.k5,
            elapsedMs: 1800 * 1000,
            startMs: 0,
            startOffsetM: 0,
            splitsMs: const [],
            avgHr: hr,
          ),
        },
        fromStartSplitsMs: const [],
      );
      return engine.LiveCandidate(
        engine.BoardInput(
          runId: id,
          date: DateTime(2026, 11, 20, 12).toUtc(),
          mode: engine.RunMode.free,
          efforts: e.efforts,
        ),
        engine.RunDerived(bestEfforts: e),
      );
    }

    var hr = const engine.EffortHr(190);
    final src = LiveContextSource.prepared(
      [run('easy', 130), run('hard', 175)],
      now: () => now,
      effortHr: () => hr,
    );
    expect(src.gateNoteFor('easy'), 'Easy effort: not used for VO2');
    expect(src.gateNoteFor('hard'), isNull);
    // A lower max HR makes the same run hard; the cache follows.
    hr = const engine.EffortHr(150);
    expect(src.gateNoteFor('easy'), isNull);
  });
}
