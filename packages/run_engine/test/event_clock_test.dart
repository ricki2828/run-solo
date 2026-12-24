import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Every way a trace can break, on made-up runs a little either side of
/// 5 km: a run tagged as the event always has a place on the 5K board; the
/// same run untagged gains nothing.
enum Fault {
  none,
  lateFirstFix,
  jumpAtStart,
  pause5s,
  pause70s,
  pauseAtEnd,
  stoppedAndResumed,
  noFix30s,
  noFix90s,
  jump60m,
  noisy,
}

const mps = 3.6;

RunFile made(double dist, Fault f) {
  final s = <Sample>[];
  final pauses = <Span>[], gaps = <Span>[];
  var t = 0, i = 0;
  var d = 0.0, unseen = 0.0;
  void add({bool fix = true, double acc = 5}) => s.add(
    Sample(
      tMs: t,
      lat: fix ? 1 + i * 1e-5 : null,
      lon: fix ? 1 : null,
      accM: fix ? acc : null,
      distM: d,
    ),
  );
  if (f == Fault.lateFirstFix) {
    for (var k = 0; k < 20; k++) {
      add(fix: false);
      t += 1000;
    }
  }
  add();
  final lost = switch (f) {
    Fault.noFix30s => 30,
    Fault.noFix90s => 90,
    _ => 0,
  };
  while (d < dist - 1e-9) {
    i++;
    t += 1000;
    if (i >= 600 && i < 600 + lost) {
      unseen += mps;
      add(fix: false);
      continue;
    }
    d += mps + unseen;
    unseen = 0;
    if (f == Fault.jumpAtStart && i == 3) d += 12;
    if (f == Fault.jump60m && i == 700) d += 60;
    if (d > dist) d = dist;
    add(acc: f == Fault.noisy && i % 5 != 0 ? 45 : 5);
    if (i == 650) {
      final ms = switch (f) {
        Fault.pause5s => 5000,
        Fault.pause70s => 70000,
        Fault.stoppedAndResumed => 40000,
        _ => 0,
      };
      if (ms > 0) {
        (f == Fault.stoppedAndResumed ? gaps : pauses).add(Span(t + 1, t + ms));
        t += ms;
      }
    }
  }
  if (f == Fault.pauseAtEnd) {
    pauses.add(Span(t + 1, t + 600000));
    t += 600000;
    add();
  }
  final start = DateTime.utc(2025, 3, 1);
  return RunFile(
    id: '00000000-0000-4000-8000-0000000000be',
    device: 'test',
    app: 'test',
    start: start,
    end: start.add(Duration(milliseconds: t)),
    tz: 'UTC',
    units: Units.km,
    mode: RunMode.free,
    samples: s,
    pauses: pauses,
    gaps: gaps,
    laps: const [],
  );
}

BoardInput input(RunFile r, {required bool tagged, int? officialMs}) {
  final a = const RunEngine().analyze(r);
  final clock = tagged
      ? EventClock.of(r, indoor: a.indoor, noisy: a.noisy)
      : EventClock.none;
  return BoardInput(
    runId: 'x',
    date: r.start,
    mode: RunMode.free,
    efforts: const BestEffortFinder().find(r, a).efforts,
    eventTagged: tagged,
    officialTimeMs: officialMs,
    runDistanceM: r.distanceM,
    runElapsedMs: clock.cleanMs,
    eventClockMs: clock.brokenMs,
  );
}

BoardRun? on5k(BoardInput i) => Leaderboards.membership(i)['be:5000'];

void main() {
  for (final f in Fault.values) {
    for (final m in [4900.0, 4990.0, 5000.0, 5001.0, 5040.0, 5250.0]) {
      test('${f.name}, ${m.round()} m: tagged has a place, never too fast', () {
        final r = made(m, f);
        final row = on5k(input(r, tagged: true))!;
        expect(row.isEvent, isTrue);
        expect(row.official, isFalse);
        // Never faster than the time really run over the distance (or over
        // 5 km of it), jumps and all.
        final shown = m < 5000 ? m : 5000.0;
        final jumped = switch (f) {
          Fault.jumpAtStart => 12,
          Fault.jump60m => 60,
          _ => 0,
        };
        expect(row.metric, greaterThanOrEqualTo((shown - jumped) / mps - 2));
        // A break is said, a GPS 5K is not called one.
        final gps = input(r, tagged: true).efforts;
        if (gps.containsKey(BestEffortDistance.k5)) {
          expect(row.byClock, isFalse);
        }
        // Untagged: only a GPS 5K counts, as before.
        final plain = on5k(input(r, tagged: false));
        expect(plain != null, gps.containsKey(BestEffortDistance.k5));
        expect(plain?.isEvent, anyOf(isNull, isFalse));
      });
    }

    test('${f.name}: with an official time it has a place too', () {
      final r = made(5001, f);
      final row = on5k(input(r, tagged: true, officialMs: 1500000))!;
      if (row.official) {
        expect(row.metric, 1500);
        expect(row.byClock, isFalse);
      } else {
        expect(row.officialMetric, 1500);
      }
    });
  }

  test('the clock keeps pauses, gaps and GPS losses in', () {
    double s(Fault f) => on5k(input(made(5001, f), tagged: true))!.metric;
    final clean = made(5001, Fault.none).elapsedMs / 1000;
    expect(s(Fault.pause5s), closeTo(clean + 5, 1));
    expect(s(Fault.pause70s), closeTo(clean + 70, 1));
    expect(s(Fault.stoppedAndResumed), closeTo(clean + 40, 1));
    expect(s(Fault.noFix90s), closeTo(clean, 1));
    expect(s(Fault.noisy), closeTo(clean, 1));
  });

  test('a pause at the line, run ended ten minutes later, is not running', () {
    final r = made(4990, Fault.pauseAtEnd);
    expect(r.elapsedMs, greaterThan(1900000));
    expect(on5k(input(r, tagged: true))!.metric, closeTo(4990 / mps, 2));
  });

  test('too short, too long or indoor: no clock, and the break is named', () {
    EventClock of(double m, Fault f, {bool indoor = false}) =>
        EventClock.of(made(m, f), indoor: indoor, noisy: false);
    expect(of(4800, Fault.pause5s).brokenMs, 0);
    expect(of(4800, Fault.pause5s).miss!.kind, EffortMissKind.pause);
    expect(of(5300, Fault.pause5s).brokenMs, 0);
    expect(of(5001, Fault.pause5s, indoor: true).brokenMs, 0);
    expect(of(5001, Fault.jump60m).miss!.kind, EffortMissKind.gpsJump);
    expect(of(5001, Fault.jumpAtStart).miss!.kind, EffortMissKind.gpsJump);
    expect(of(5001, Fault.noFix90s).miss!.kind, EffortMissKind.gpsDropped);
    expect(of(4990, Fault.noFix30s).miss!.kind, EffortMissKind.gpsDropped);
    expect(
      of(5001, Fault.stoppedAndResumed).miss!.kind,
      EffortMissKind.recordingStopped,
    );
    expect(of(5001, Fault.none).miss, isNull);
  });

  test('a warm-up before the event leaves no start-to-finish time', () {
    final r = made(5001, Fault.pause5s);
    final c = EventClock.of(r, indoor: false, noisy: false, warmUp: true);
    expect(c.brokenMs, 0);
    expect(c.cleanMs, 0);
  });
}
