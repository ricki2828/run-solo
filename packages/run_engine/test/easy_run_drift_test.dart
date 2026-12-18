import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Easy-run drift and aerobic efficiency (EF), synthetic series only.
void main() {
  final start = DateTime.utc(2026, 10, 18, 6);
  final zones = HrZones.percentMax(200);

  RunFile run({
    int seconds = 1800,
    int? Function(int t)? hr,
    double Function(int t)? dist,
    RunMode mode = RunMode.free,
    double? incline,
    List<Span> pauses = const [],
  }) => RunFile(
    id: '00000000-0000-4000-8000-000000000002',
    device: 'test',
    app: 'test',
    start: start,
    end: start.add(Duration(seconds: seconds)),
    tz: 'UTC',
    mode: mode,
    units: Units.km,
    laps: const [],
    pauses: pauses,
    treadmillInclinePct: incline,
    samples: [
      for (var t = 0; t <= seconds; t++)
        Sample(tMs: t * 1000, hr: hr?.call(t), distM: dist?.call(t) ?? t * 3.0),
    ],
  );

  EasyRunDrift? of(
    RunFile r, {
    RunMode mode = RunMode.free,
    bool maxKnown = true,
    TruePaceFactors factors = TruePaceFactors.none,
  }) => EasyRunDrift.of(
    r,
    mode,
    maxHr: 200,
    maxKnown: maxKnown,
    zones: zones,
    factors: factors,
  );

  test('flat steady run: no drift, EF is speed over HR', () {
    final e = of(run(hr: (_) => 130))!;
    expect(e.driftPct, 0);
    // 3 m/s = 180 m/min over 130 bpm.
    expect(e.ef, closeTo(180 / 130, 0.001));
    expect(e.avgHr, 130);
  });

  test('drifting run: more beats for the same pace in the second half', () {
    final e = of(run(hr: (t) => t <= 900 ? 125 : 139))!;
    expect(e.driftPct, greaterThan(3));
    expect(e.driftPct, lessThan(15));
  });

  test('drift is larger the more HR climbs', () {
    final small = of(run(hr: (t) => t <= 900 ? 128 : 132))!.driftPct;
    final big = of(run(hr: (t) => t <= 900 ? 120 : 138))!.driftPct;
    expect(big, greaterThan(small));
  });

  test('EF uses true speed: hills and heat factors lift it', () {
    final e = of(
      run(hr: (_) => 130),
      factors: const TruePaceFactors(grade: 0.9),
    )!;
    // True pace = raw pace x 0.9, so true speed = 180 / 0.9 = 200 m/min.
    expect(e.ef, closeTo(200 / 130, 0.001));
  });

  test('non-finite or zero factors: null', () {
    for (final g in [double.nan, double.infinity, 0.0]) {
      expect(
        of(
          run(hr: (_) => 130),
          factors: TruePaceFactors(grade: g),
        ),
        isNull,
      );
    }
  });

  test('non-finite distance: null, never a throw', () {
    final r = run(
      hr: (_) => 130,
      dist: (t) => t < 900 ? t * 3.0 : double.infinity,
    );
    expect(() => of(r), returnsNormally);
    expect(of(r), isNull);
  });

  test('short run (under 20 min): null', () {
    expect(of(run(seconds: 1100, hr: (_) => 130)), isNull);
  });

  test('hard run: null (that is How hard, not an easy run)', () {
    expect(of(run(hr: (_) => 175)), isNull);
  });

  test('tempo-ish Z3 run is not steady Z1-Z2: null', () {
    expect(of(run(hr: (_) => 150)), isNull);
  });

  test('no HR at all: null', () {
    expect(of(run()), isNull);
  });

  test('HR on under 80% of the run: null', () {
    expect(of(run(hr: (t) => t < 1300 ? 130 : null)), isNull);
  });

  test('treadmill: null', () {
    expect(
      of(
        run(hr: (_) => 130, mode: RunMode.treadmill),
        mode: RunMode.treadmill,
      ),
      isNull,
    );
    expect(of(run(hr: (_) => 130, incline: 1.0)), isNull);
  });

  test('fallback max HR: null (nothing is easy against a made-up max)', () {
    expect(of(run(hr: (_) => 130), maxKnown: false), isNull);
  });

  test('other run types: null', () {
    for (final m in [RunMode.intervals, RunMode.cooper, RunMode.laps]) {
      expect(
        of(
          run(hr: (_) => 130, mode: m),
          mode: m,
        ),
        isNull,
      );
    }
  });

  test('no distance covered: null', () {
    expect(of(run(hr: (_) => 130, dist: (_) => 0)), isNull);
  });

  test('result never changes HowHard semantics', () {
    final r = run(hr: (_) => 130);
    expect(
      HowHard.of(r, RunMode.free, maxHr: 200, maxKnown: true, zones: zones),
      isNull,
    );
    expect(of(r), isNotNull);
  });
}
