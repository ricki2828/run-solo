import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/event_names.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/progress/progress_build.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/run_index.dart' show IndexRow;
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/state/zone_histogram.dart' show HrHist;

/// Age Norms count hard efforts only (AN1) and say which run set them (AN2).
void main() {
  final now = DateTime(2026, 12, 19, 9);
  const hr = engine.EffortHr(190);

  RunSummary free(
    String id, {
    required int bpm,
    int minutes = 25,
    double km = 5,
    IndexRow? row,
    DateTime? start,
  }) => RunSummary(
    id: id,
    mode: RecordMode.free,
    start: start ?? DateTime(2026, 12, 17, 7),
    durationMs: minutes * 60000,
    distanceM: km * 1000,
    laps: 0,
    hrHist: HrHist(bpm, [minutes * 60]),
    row: row,
  );

  ProgressSnapshot snap(List<RunSummary> runs, {engine.EffortHr? gate = hr}) =>
      buildProgressSnapshot(
        runs,
        now: now,
        sex: ProfileSex.male,
        birthYear: 1980,
        hr: gate,
      );

  test('an easy-HR run never places you in the pack', () {
    final s = snap([free('jog', bpm: 125)]);
    expect(s.pack, isNull);
    expect(s.needsHardEffort, isTrue);
  });

  test('an eased goal run is not a reading, whatever its HR', () {
    final eased = free(
      'eased',
      bpm: 175,
      row: const IndexRow(lapCount: 0, goalEased: true),
    );
    expect(ProgressRun(eased).vdot, isNull);
    final s = snap([eased]);
    expect(s.pack, isNull);
    expect(s.needsHardEffort, isTrue);
  });

  test('the same run not eased counts', () {
    final s = snap([free('goal', bpm: 175)]);
    expect(s.pack, isNotNull);
    expect(s.needsHardEffort, isFalse);
  });

  test('an easy jog after a hard 5K leaves the pack on the hard one', () {
    final hard = free('hard', bpm: 175, start: DateTime(2026, 12, 10, 7));
    final jog = free('jog', bpm: 125, minutes: 40);
    final withJog = snap([hard, jog]).pack!;
    final alone = snap([hard]).pack!;
    expect(withJog.percentile, alone.percentile);
    expect(withJog.source, '5K');
  });

  test('a hot, humid hard run is read on True Pace', () {
    const hot = IndexRow(lapCount: 0, heatFactor: 0.94, truePaceSecPerKm: 280);
    final plain = free('cool', bpm: 175);
    final humid = free('humid', bpm: 175, row: hot);
    expect(ProgressRun(humid).vdot!, greaterThan(ProgressRun(plain).vdot!));
    expect(ProgressRun(humid).rawVdot, ProgressRun(plain).vdot);
    final p = snap([humid]).pack!;
    expect(p.fiveKTrueMs!, lessThan(p.fiveKRawMs!));
  });

  test('the pack names its run: source, 5K time and date', () {
    final p = snap([free('five', bpm: 175)]).pack!;
    expect(p.source, '5K');
    expect(p.at, DateTime(2026, 12, 17, 7));
    expect(p.fiveKTrueMs, isNotNull);
  });

  test('a hard interval session and a Cooper test still qualify', () {
    final intervals = RunSummary(
      id: 'int',
      mode: RecordMode.intervals,
      start: DateTime(2026, 12, 16, 7),
      durationMs: 32 * 60000,
      distanceM: 6800,
      laps: 8,
      row: const IndexRow(
        lapCount: 8,
        eligibleAsPrior: true,
        workPaceSecPerKm: 270,
      ),
    );
    final s = snap([intervals]);
    expect(s.pack, isNotNull);
    expect(s.pack!.source, 'intervals');
  });

  test('a hot hard interval session is read on True Pace too', () {
    RunSummary session(double heat) => RunSummary(
      id: 'int$heat',
      mode: RecordMode.intervals,
      start: DateTime(2026, 12, 16, 7),
      durationMs: 32 * 60000,
      distanceM: 6800,
      laps: 8,
      row: IndexRow(
        lapCount: 8,
        eligibleAsPrior: true,
        workPaceSecPerKm: 270,
        heatFactor: heat,
      ),
    );
    final cool = ProgressRun(session(1)).vdot!;
    final hot = ProgressRun(session(0.94)).vdot!;
    expect(hot, greaterThan(cool));
    expect(ProgressRun(session(0.94)).rawVdot, cool);
  });

  test('a 4.8 km hard run is named by its distance, not called a 5K', () {
    final p = snap([free('short', bpm: 175, km: 4.8)]).pack!;
    expect(p.source, '4.8K run');
  });

  test('outside the age bands there is nothing a hard effort would unlock', () {
    final s = buildProgressSnapshot(
      [free('five', bpm: 175)],
      now: now,
      sex: ProfileSex.male,
      birthYear: 2008,
      hr: hr,
    );
    expect(s.pack, isNull);
    expect(s.needsHardEffort, isFalse);
  });

  test('a Cooper run with no valid result is not a reading', () {
    final bad = RunSummary(
      id: 'cooper',
      mode: RecordMode.cooper,
      start: DateTime(2026, 12, 17, 7),
      durationMs: 8 * 60000,
      distanceM: 1800,
      laps: 0,
    );
    expect(ProgressRun(bad).vdot, isNull);
  });

  test('an event run is read over 5 km, not as a 1 km rep', () {
    // 25:00 for 5 km (5:00/km): the 5K equivalent is 25:00, not minutes slower.
    final event = RunSummary(
      id: 'event',
      mode: RecordMode.intervals,
      start: DateTime(2026, 12, 13, 8),
      durationMs: 25 * 60000,
      distanceM: 5000,
      laps: 0,
      spec: engine.SessionSpec.parkrun(kEventNames.parkrun),
      row: const IndexRow(
        lapCount: 0,
        eligibleAsPrior: true,
        workPaceSecPerKm: 300,
      ),
    );
    final p = snap([event]).pack!;
    expect(p.source, kEventNames.parkrun);
    expect(p.fiveKTrueMs! / 60000, closeTo(25, 0.3));
  });
}
