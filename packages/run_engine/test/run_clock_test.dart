import 'dart:io';

import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

import 'helpers.dart';

/// What the recorder and the watch really write (`test/fixtures/contract`).
List<RunFile> contractRuns() => [
  for (final f in Directory('test/fixtures/contract').listSync())
    if (f is File && f.path.endsWith('.json'))
      RunFileCodec.decode(f.readAsStringSync()),
];

void main() {
  final zones = HrZones.custom([120, 140, 160, 180]);

  /// 1 Hz, 4 m/s while moving, standing still inside [off]; [hr] per second.
  RunFile run(
    int seconds, {
    List<Span> pauses = const [],
    List<Span> gaps = const [],
    int? Function(int s)? hr,
    bool samplesWhileOff = true,
    double gapJumpM = 0,
    int endExtraMs = 0,
  }) {
    final off = [...pauses, ...gaps];
    var d = 0.0;
    final samples = <Sample>[];
    for (var s = 0; s <= seconds; s++) {
      final ms = s * 1000;
      if (s > 0 && !off.any((p) => ms > p.t0Ms && ms <= p.t1Ms)) d += 4;
      if (gaps.any((g) => ms == g.t1Ms)) d += gapJumpM;
      if (!samplesWhileOff && off.any((p) => ms > p.t0Ms && ms < p.t1Ms)) {
        continue;
      }
      samples.add(Sample(tMs: ms, distM: d, hr: hr == null ? 130 : hr(s)));
    }
    final base = fixture('easy_free_run').run;
    return RunFile(
      id: base.id,
      device: base.device,
      app: base.app,
      start: base.start,
      end: base.start.add(Duration(milliseconds: seconds * 1000 + endExtraMs)),
      tz: base.tz,
      mode: RunMode.free,
      units: Units.km,
      laps: const [],
      pauses: pauses,
      gaps: gaps,
      samples: samples,
    );
  }

  void addsUp(RunFile r) {
    final c = RunClock.of(r);
    expect(c.movingMs + c.pausedMs + c.gapMs, c.elapsedMs);
    expect(c.movingMs, RunTimes.movingMs(r));
    final s = c.seconds;
    expect(s.moving + s.paused + s.gap, c.elapsedMs ~/ 1000);
    expect(c.zoneMs(zones).fold(0.0, (a, b) => a + b), c.movingMs);
    expect(c.zoneSeconds(zones).fold(0, (a, b) => a + b), s.moving);
    final parts = c.splits(1000, zones);
    for (final p in parts) {
      expect(p.movingMs + p.pausedMs + p.gapMs, p.elapsedMs);
    }
    if (parts.isNotEmpty) {
      expect(
        parts.fold(0, (a, p) => a + p.pausedMs),
        c.pausedMs,
        reason: 'every stop is in a split, once',
      );
    }
  }

  group('moving + paused + not recorded = elapsed', () {
    test('no stops', () => addsUp(run(900)));
    test('part seconds at the end', () => addsUp(run(900, endExtraMs: 941)));
    test('stops', () {
      addsUp(
        run(
          900,
          pauses: const [Span(300000, 370000), Span(600400, 630900)],
          endExtraMs: 700,
        ),
      );
    });
    test('an auto-pause the runner took over is one stop, not auto', () {
      final r = run(
        900,
        pauses: const [
          Span(300000, 320000, auto: true),
          Span(320000, 360000),
          Span(500000, 510000, auto: true),
        ],
      );
      addsUp(r);
      final c = RunClock.of(r);
      expect(
        [for (final s in c.stops) (s.ms, s.auto)],
        [(60000, false), (10000, true)],
      );
    });
    test('overlapping pauses count once', () {
      final r = run(
        900,
        pauses: const [Span(300000, 340000), Span(320000, 360000)],
      );
      addsUp(r);
      expect(RunClock.of(r).pausedMs, 60000);
    });
    test('a recording gap is not a pause and not moving', () {
      final r = run(900, gaps: const [Span(400000, 460000)]);
      addsUp(r);
      final c = RunClock.of(r);
      expect((c.pausedMs, c.gapMs, c.movingMs), (0, 60000, 840000));
    });
    test('a gap inside a pause is only the pause', () {
      final r = run(
        900,
        pauses: const [Span(400000, 500000)],
        gaps: const [Span(420000, 460000)],
      );
      addsUp(r);
      expect(RunClock.of(r).gapMs, 0);
    });
    test('a pause past the end is cut to the run', () {
      final r = run(900, pauses: const [Span(880000, 990000)]);
      addsUp(r);
      expect(RunClock.of(r).pausedMs, 20000);
    });
    test('every recorder fixture', () {
      final all = contractRuns();
      expect(all.where((r) => r.pauses.isNotEmpty), isNotEmpty);
      for (final f in all) {
        addsUp(f);
      }
    });
  });

  group('splits', () {
    test('a stop leaves the moving time and stays in the elapsed time', () {
      final r = run(1000, pauses: const [Span(600000, 670000)]);
      final s = RunClock.of(r).splits(1000, zones);
      expect(s[0].movingMs, 250000);
      expect(s[0].elapsedMs, 250000);
      expect(s[2].movingMs, 250000);
      expect(s[2].elapsedMs, 320000);
      expect(s[2].stops.single.ms, 70000);
      expect(s[2].movingPaceSecPerKm, 250);
      expect(s[2].elapsedPaceSecPerKm, 320);
      expect(s[1].stops, isEmpty);
      expect(s[3].stops, isEmpty);
    });

    test('a stop right on the mark is in one split only', () {
      final r = run(1000, pauses: const [Span(500000, 560000)]);
      final s = RunClock.of(r).splits(1000, zones);
      expect([for (final p in s) p.pausedMs], [0, 0, 60000, 0]);
    });

    test('the same with no samples written while paused', () {
      final r = run(
        1000,
        pauses: const [Span(600000, 670000)],
        samplesWhileOff: false,
      );
      final s = RunClock.of(r).splits(1000, zones);
      expect(s[2].movingMs, 250000);
      expect(s[2].pausedMs, 70000);
    });

    test('ground jumped over a recording gap is not run at speed', () {
      final r = run(
        1000,
        gaps: const [Span(300000, 360000)],
        samplesWhileOff: false,
        gapJumpM: 200,
      );
      final s = RunClock.of(r).splits(1000, zones);
      expect(s[1].gapMs, 60000);
      expect(s[1].movingPaceSecPerKm, closeTo(250, 2));
      expect(RunClock.of(r).avgPaceSecPerKm, closeTo(250, 2));
    });

    test('a gap that jumps a mark: no pace on either side of it', () {
      // 4 m/s; recording stops at 1.8 km for 150 s and is back at 2.3 km.
      final r = run(
        1050,
        gaps: const [Span(450000, 600000)],
        samplesWhileOff: false,
        gapJumpM: 500,
      );
      addsUp(r);
      final s = RunClock.of(r).splits(1000, zones);
      expect(
        [
          for (final p in s)
            if (p.edgeLost) p.index + 1,
        ],
        [2, 3],
      );
      expect(s[0].movingPaceSecPerKm, 250);
      for (final p in s.where((p) => p.edgeLost)) {
        expect(p.movingPaceSecPerKm, isNull);
        expect(p.elapsedPaceSecPerKm, isNull);
      }
      expect(s[3].movingPaceSecPerKm, closeTo(250, 0.01));
      // The ground each of them ran while recording, and its time.
      expect((s[1].offM, s[1].movingMs), (200, 200000));
      expect((s[2].offM, s[2].movingMs), (300, 175000));
      expect(RunClock.of(r).avgPaceSecPerKm, closeTo(250, 0.01));
    });

    test('a gap over more than one mark: every split it touches', () {
      final r = run(
        1050,
        gaps: const [Span(450000, 600000)],
        samplesWhileOff: false,
        gapJumpM: 1500,
      );
      addsUp(r);
      final s = RunClock.of(r).splits(1000, zones);
      expect(
        [
          for (final p in s)
            if (p.edgeLost) p.index + 1,
        ],
        [2, 3, 4],
      );
      expect(s[4].movingPaceSecPerKm, closeTo(250, 0.01));
    });

    test('ground walked while paused over a mark is in neither pace', () {
      final base = run(1000, pauses: const [Span(450000, 600000)]);
      // 300 m more while paused, from 1.8 to 2.1 km, 2 m a second.
      double extra(int ms) => ((ms - 450000) / 500).clamp(0, 300).toDouble();
      final r = base.copyWith(
        samples: [
          for (final p in base.samples)
            Sample(tMs: p.tMs, distM: p.distM + extra(p.tMs), hr: p.hr),
        ],
      );
      final s = RunClock.of(r).splits(1000, zones);
      expect(s[1].movingPaceSecPerKm, closeTo(250, 0.01));
      expect(s[2].movingPaceSecPerKm, closeTo(250, 0.01));
      expect(s.any((p) => p.edgeLost), isFalse);
    });

    test('the last part shows with a pace, or when it holds a stop', () {
      // 3.6 km, 3.04 km, and 3.04 km with a stop in the last 40 m.
      final long = RunClock.of(run(900)).splits(1000, zones);
      expect(long.length, 4);
      expect(long.last.full, isFalse);
      expect(long.last.distanceM, closeTo(600, 0.01));
      expect(RunClock.of(run(760)).splits(1000, zones).length, 3);
      final stop = RunClock.of(run(790, pauses: const [Span(755000, 785000)]))
          .splits(1000, zones);
      expect(stop.length, 4);
      expect(stop.last.pausedMs, 30000);
      expect(stop.last.movingPaceSecPerKm, isNull);
    });

    test('under one unit: only the last part; no distance: nothing', () {
      expect(RunClock.of(run(100)).splits(1000, zones).single.full, isFalse);
      final still = run(100).copyWith(
        samples: [
          for (var s = 0; s <= 100; s++) Sample(tMs: s * 1000, distM: 0),
        ],
      );
      expect(RunClock.of(still).splits(1000, zones), isEmpty);
    });

    test('heart rate leaves out the stop, and needs half of the split', () {
      final r = run(
        1000,
        pauses: const [Span(600000, 670000)],
        hr: (s) => s > 600 && s < 670
            ? 90
            : s < 250
            ? (s < 100 ? 150 : null)
            : 150,
      );
      final s = RunClock.of(r).splits(1000, zones);
      expect(s[0].avgHr, isNull);
      expect(s[0].zone, isNull);
      expect(s[2].avgHr, closeTo(150, 0.5));
      expect(s[2].zone, 3);
    });
  });

  test('time without a reading is its own part, not a zone', () {
    final r = run(1000, hr: (s) => s < 500 ? 130 : null);
    final z = RunClock.of(r).zoneMs(zones);
    expect(z[2], 500000);
    expect(z[0], 500000);
  });
}
