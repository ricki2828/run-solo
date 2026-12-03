import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Which Free runs may be asked "was this a 12-minute test?".
void main() {
  final start = DateTime.utc(2026, 10, 18, 6);

  RunFile run({
    int seconds = 768,
    RunMode mode = RunMode.free,
    List<Span> pauses = const [],
    List<Lap> laps = const [],
  }) => RunFile(
    id: '00000000-0000-4000-8000-000000000001',
    device: 'test',
    app: 'test',
    start: start,
    end: start.add(Duration(seconds: seconds)),
    tz: 'UTC',
    mode: mode,
    units: Units.km,
    laps: laps,
    pauses: pauses,
    samples: [
      for (var t = 0; t <= seconds; t++)
        Sample(
          tMs: t * 1000,
          lat: -33.86 + t * 3.5 / 111195,
          lon: 151.21,
          accM: 5,
          distM: t * 3.5,
        ),
    ],
  );

  CooperResult? candidate(RunFile r, {RunSidecar? sidecar}) =>
      CooperRetag.candidate(
        r,
        const RunEngine().analyze(r, sidecar: sidecar, now: r.end),
        sidecar,
      );

  test('a 12.8 minute Free run is its first 12 minutes', () {
    final test = candidate(run())!;
    expect(test.testDistanceM, closeTo(2520, 5));
  });

  test('too short, too long, or paused inside the test is not asked', () {
    expect(candidate(run(seconds: 11 * 60)), isNull);
    expect(candidate(run(seconds: 14 * 60)), isNull);
    expect(candidate(run(pauses: const [Span(300000, 320000)])), isNull);
  });

  test('a run already re-tagged, or not recorded as Free, is not asked', () {
    final r = run();
    expect(
      candidate(
        r,
        sidecar: RunSidecar(runId: r.id, runTypeOverride: RunMode.cooper),
      ),
      isNull,
    );
    expect(candidate(run(mode: RunMode.trail)), isNull);
  });

  test('a re-tagged Free run is read from the start whatever its laps', () {
    final r = run(
      laps: const [
        Lap(
          index: 0,
          t0Ms: 0,
          t1Ms: 60000,
          d0M: 0,
          d1M: 210,
          kind: LapKind.manual,
        ),
        Lap(
          index: 1,
          t0Ms: 60000,
          t1Ms: 768000,
          d0M: 210,
          d1M: 2688,
          kind: LapKind.manual,
        ),
      ],
    );
    expect(CooperProjection.testStartMs(r), 0);
  });
}
