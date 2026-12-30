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

const mps = 3.3;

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
  final efforts = const BestEffortFinder().find(r, a).efforts;
  final clock = tagged
      ? EventClock.of(
          r,
          indoor: a.indoor,
          noisy: a.noisy,
          has5k: efforts.containsKey(BestEffortDistance.k5),
        )
      : EventClock.none;
  return BoardInput(
    runId: 'x',
    date: r.start,
    mode: RunMode.free,
    efforts: efforts,
    eventTagged: tagged,
    officialTimeMs: officialMs,
    runDistanceM: r.distanceM,
    runElapsedMs: clock.cleanMs,
    eventClockMs: clock.brokenMs,
    eventMovingMs: clock.movingMs,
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
        final clean = f == Fault.none || f == Fault.lateFirstFix;
        expect(
          row.byClock,
          !gps.containsKey(BestEffortDistance.k5) && !(clean && m < 5000),
        );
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
        EventClock.of(made(m, f), indoor: indoor, noisy: false, has5k: false);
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
    final c = EventClock.of(
      r,
      indoor: false,
      noisy: false,
      has5k: false,
      warmUp: true,
    );
    expect(c.brokenMs, 0);
    expect(c.cleanMs, 0);
  });

  test('running on after a pause with GPS lost is not trimmed', () {
    // 60 s pause, then 60 s of running with no fix: distance stands still.
    final base = made(4910, Fault.none);
    final t = base.elapsedMs, last = base.samples.last;
    final r = base.copyWith(
      pauses: [Span(t + 1, t + 60000)],
      samples: [
        ...base.samples,
        for (var s = 61; s <= 120; s++)
          Sample(tMs: t + s * 1000, distM: last.distM),
      ],
    );
    expect(on5k(input(r, tagged: true))!.metric, closeTo(t / 1000 + 120, 1));
  });

  test('a stop short of the line stays in the time', () {
    final base = made(4990, Fault.none);
    final at = base.samples[base.samples.length - 4].tMs;
    final r = base.copyWith(
      pauses: [Span(at + 1, at + 30000)],
      samples: [
        for (final s in base.samples)
          s.tMs <= at ? s : s.copyWith(tMs: s.tMs + 30000),
      ],
    );
    expect(
      on5k(input(r, tagged: true))!.metric,
      closeTo(base.elapsedMs / 1000 + 30, 1),
    );
  });

  test('an official time far too fast for a broken run is ignored; a watch '
      'left running never blocks a real one', () {
    final r = made(5001, Fault.pause70s);
    expect(on5k(input(r, tagged: true, officialMs: 843000))!.byClock, isTrue);
    expect(on5k(input(r, tagged: true, officialMs: 1516000))!.official, isTrue);
    final last = r.samples.last;
    final left = r.copyWith(
      samples: [
        ...r.samples,
        for (var s = 1; s <= 2400; s++)
          Sample(
            tMs: last.tMs + s * 1000,
            lat: last.lat,
            lon: last.lon,
            accM: 5,
            distM: last.distM,
          ),
      ],
    );
    final row = on5k(input(left, tagged: true, officialMs: 1516000))!;
    expect(row.official, isTrue);
    expect(row.metric, 1516);
  });

  test('before its efforts are ready a run with a GPS 5K shows no clock', () {
    final r = made(5100, Fault.none);
    final c = EventClock.of(r, indoor: false, noisy: false, has5k: true);
    final pending = BoardInput(
      runId: 'x',
      date: r.start,
      mode: RunMode.free,
      eventTagged: true,
      runDistanceM: r.distanceM,
      runElapsedMs: c.cleanMs,
      eventClockMs: c.brokenMs,
    );
    expect(on5k(pending), isNull);
  });

  test('a best with no GPS 5K leaves the live ghost on the best that has '
      'one', () {
    LiveCandidate c(String id, RunFile r, {bool tagged = false}) {
      final i = input(r, tagged: tagged);
      final a = const RunEngine().analyze(r);
      return LiveCandidate(
        BoardInput(
          runId: id,
          date: i.date,
          mode: i.mode,
          efforts: i.efforts,
          eventTagged: tagged,
          runDistanceM: i.runDistanceM,
          eventClockMs: tagged ? 1200000 : 0,
        ),
        RunDerived(bestEfforts: const BestEffortFinder().find(r, a)),
      );
    }

    LiveBoardPlan plan(List<LiveCandidate> runs) => LivePlanner.plan(
      mode: RunMode.free,
      runs: runs,
    ).boards.firstWhere((b) => b.key == 'be:5000');
    final plain = [
      c('a', made(5200, Fault.none)),
      c('b', made(5300, Fault.none)),
    ];
    final before = plan(plain);
    expect(before.pbSplitsMs, hasLength(5));
    expect(before.pbSplitsLabel, isNull, reason: 'it is the best');
    final tagged = c('t', made(5001, Fault.pause70s), tagged: true);
    final after = plan([...plain, tagged]);
    expect(after.pbSplitsMs, before.pbSplitsMs);
    // It is not the best any more, and is not called that.
    expect(after.pbSplitsLabel, '5K');
    // "New best" still has to beat the tagged run.
    expect(
      after.entries.map((e) => e.finalMetric).reduce((a, b) => a < b ? a : b),
      1200000,
    );
    // One run to race is too few, with or without the tagged one.
    expect(
      LivePlanner.plan(
        mode: RunMode.free,
        runs: [plain.first, tagged],
      ).boards.where((b) => b.key == 'be:5000'),
      isEmpty,
    );
  });

  test('many tagged runs with no GPS 5K never crowd out the runs to race', () {
    final gps = made(5200, Fault.none), broken = made(5001, Fault.pause70s);
    const finder = BestEffortFinder();
    final gpsDerived = RunDerived(
      bestEfforts: finder.find(gps, const RunEngine().analyze(gps)),
    );
    final brokenDerived = RunDerived(
      bestEfforts: finder.find(broken, const RunEngine().analyze(broken)),
    );
    LiveCandidate c(int day, {required bool tagged}) => LiveCandidate(
      BoardInput(
        runId: '${tagged ? 't' : 'g'}$day',
        date: DateTime.utc(2025, 1, 1).add(Duration(days: day)),
        mode: RunMode.free,
        efforts: tagged ? const {} : gpsDerived.bestEfforts.efforts,
        eventTagged: tagged,
        runDistanceM: 5001,
        eventClockMs: tagged ? 1200000 + day * 1000 : 0,
      ),
      tagged ? brokenDerived : gpsDerived,
    );
    final board = LivePlanner.plan(
      mode: RunMode.free,
      runs: [
        for (var i = 0; i < 20; i++) c(i, tagged: false),
        for (var i = 100; i < 112; i++) c(i, tagged: true),
      ],
    ).boards.firstWhere((b) => b.key == 'be:5000');
    final short = board.entries.where((e) => e.fromStartSplitsMs!.length < 5);
    expect(short.map((e) => e.runId), ['t100'], reason: 'the fastest only');
    expect(board.entries.length, lessThanOrEqualTo(LivePlanner.maxEntries));
    expect(board.entries.length - 1, greaterThanOrEqualTo(10));
    expect(board.pbSplitsMs, hasLength(5));
  });

  test('the typo check covers a run over 5.25 km, and never refuses a real '
      'time for walking or jogging around the event', () {
    bool takes(RunFile r, int s) =>
        on5k(input(r, tagged: true, officialMs: s * 1000))?.official ?? false;
    final long = made(5400, Fault.pause70s);
    expect(takes(long, 843), isFalse);
    expect(takes(long, 1516), isTrue);

    /// [r] with [m] more metres at [speed] after it.
    RunFile then(RunFile r, double m, double speed) {
      final z = r.samples.last;
      return r.copyWith(
        samples: [
          ...r.samples,
          for (var s = 1; s * speed <= m; s++)
            Sample(
              tMs: z.tMs + s * 1000,
              lat: z.lat! + s * 1e-5,
              lon: z.lon,
              accM: 5,
              distM: z.distM + s * speed,
            ),
        ],
      );
    }

    // GPS read the event as 4.3 km, then a 900 m walk to the car.
    expect(takes(then(made(4300, Fault.pause70s), 900, 1.3), 1440), isTrue);
    // The event, then 2 km of slow jogging, all in one recording.
    expect(takes(then(made(5001, Fault.pause70s), 2000, 2.4), 1516), isTrue);
  });
}
