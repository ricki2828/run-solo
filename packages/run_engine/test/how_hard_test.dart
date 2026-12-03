import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// "How hard was it": from the run's own heart rate.
void main() {
  final start = DateTime.utc(2026, 10, 18, 6);
  final zones = HrZones.percentMax(200);

  RunFile run({
    int seconds = 720,
    int? Function(int t)? hr,
    double Function(int t)? dist,
  }) => RunFile(
    id: '00000000-0000-4000-8000-000000000001',
    device: 'test',
    app: 'test',
    start: start,
    end: start.add(Duration(seconds: seconds)),
    tz: 'UTC',
    mode: RunMode.free,
    units: Units.km,
    laps: const [],
    samples: [
      for (var t = 0; t <= seconds; t++)
        Sample(tMs: t * 1000, hr: hr?.call(t), distM: dist?.call(t) ?? t * 3.0),
    ],
  );

  HowHard? of(
    RunFile r, {
    RunMode mode = RunMode.free,
    int? rest,
    bool maxKnown = true,
  }) => HowHard.of(
    r,
    mode,
    maxHr: 200,
    maxKnown: maxKnown,
    zones: zones,
    restingHr: rest,
  );

  test('share of reserve with a resting HR, else of max', () {
    final r = run(hr: (_) => 180);
    expect(of(r, rest: 50)!.percent, 87);
    expect(of(r, rest: 50)!.ofReserve, isTrue);
    expect(of(r)!.percent, 90);
    expect(of(r)!.ofReserve, isFalse);
  });

  test('minutes in zones 4 and 5', () {
    final h = of(run(hr: (t) => t <= 360 ? 170 : 190))!;
    expect(h.z4Seconds, 360);
    expect(h.z5Seconds, 360);
  });

  test('drift: the same pace for more beats in the second half', () {
    // A test: the halves are of the 10 minutes after the first two.
    final h = of(run(hr: (t) => t <= 420 ? 170 : 187), mode: RunMode.cooper)!;
    expect(h.driftPct, 9);
  });

  test('the climb at the start is not drift', () {
    int ramp(int t) => t < 120 ? 100 + (75 * t / 120).round() : 175;
    expect(of(run(hr: ramp), mode: RunMode.cooper)!.driftPct, 0);
    // A run skips its first km.
    expect(of(run(seconds: 900, hr: ramp))!.driftPct, 0);
  });

  test('drift is read on the road only; the rest is still shown', () {
    for (final mode in [RunMode.intervals, RunMode.trail, RunMode.treadmill]) {
      final h = of(run(hr: (_) => 180), mode: mode)!;
      expect(h.driftPct, isNull, reason: '$mode');
      expect(h.percent, 90);
    }
  });

  test('an easy run is not shown, a test always is', () {
    final easy = run(hr: (_) => 130);
    expect(of(easy), isNull);
    expect(of(easy, mode: RunMode.cooper)!.percent, 65);
  });

  test('a fallback max HR shows tests only', () {
    final r = run(hr: (_) => 185);
    expect(of(r, maxKnown: false), isNull);
    expect(of(r, mode: RunMode.cooper, maxKnown: false), isNotNull);
  });

  test('too little HR is not read', () {
    expect(of(run(hr: (t) => t < 400 ? 180 : null)), isNull);
    expect(of(run()), isNull);
  });

  test('a test counts its 12 minutes only', () {
    final r = run(seconds: 780, hr: (t) => t <= 720 ? 180 : 100);
    expect(of(r, mode: RunMode.cooper)!.percent, 90);
  });
}
