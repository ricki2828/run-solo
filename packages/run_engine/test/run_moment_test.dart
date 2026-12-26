import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  final zones = HrZones.custom([120, 140, 160, 180]);

  /// A run of whole km at [paces] (s/km) with [hr] per km and [stopS] seconds
  /// standing in the middle of a km.
  RunFile run(
    List<int> paces, {
    List<int?>? hr,
    Map<int, int> stopS = const {},
    bool gap = false,
  }) {
    var t = 0, d = 0.0;
    final pauses = <Span>[];
    final samples = <Sample>[Sample(tMs: 0, distM: 0, hr: hr?[0])];
    for (final (k, p) in paces.indexed) {
      for (var s = 1; s <= p; s++) {
        t += 1000;
        d = 1000.0 * k + 1000 * s / p;
        samples.add(Sample(tMs: t, distM: d, hr: hr?[k]));
        if (s == p ~/ 2 && stopS.containsKey(k)) {
          pauses.add(Span(t, t + stopS[k]! * 1000));
          t += stopS[k]! * 1000;
          samples.add(Sample(tMs: t, distM: d, hr: hr?[k]));
        }
      }
    }
    final base = fixture('easy_free_run').run;
    return RunFile(
      id: base.id,
      device: base.device,
      app: base.app,
      start: base.start,
      end: base.start.add(Duration(milliseconds: t)),
      tz: base.tz,
      mode: RunMode.free,
      units: Units.km,
      laps: const [],
      pauses: gap ? const [] : pauses,
      gaps: gap ? pauses : const [],
      samples: samples,
    );
  }

  RunMoment? of(
    RunFile r, {
    double gps = 1,
    bool maxKnown = true,
    List<Climb>? climbs,
    bool withDrift = true,
    double? fade,
  }) {
    final clock = RunClock.of(r);
    return RunMoment.of(
      clock: clock,
      splits: clock.splits(1000, zones),
      gpsQuality: gps,
      maxKnown: maxKnown,
      zoneSeconds: clock.zoneSeconds(zones),
      climbs: climbs,
      halfFade: fade,
      drift: withDrift
          ? EasyRunDrift.of(
              r,
              RunMode.free,
              maxHr: 190,
              maxKnown: maxKnown,
              zones: zones,
            )
          : null,
    );
  }

  final flat = List.filled(6, const Climb(3, 3));
  const steady = [340, 332, 325, 330, 329, 330];
  const calm = [125, 131, 133, 134, 134, 134];

  group('held', () {
    test('the second half at one pace and heart rate', () {
      final m = of(run(steady, hr: calm))!;
      expect(m.kind, RunMomentKind.held);
      expect((m.from, m.to), (3, 5));
      expect(m.paceSecPerKm, closeTo(329.7, 0.2));
      expect((m.avgHr, m.zone), (134, 2));
    });

    test('says less without a heart rate or a real max', () {
      final bare = of(run(steady))!;
      expect(bare.kind, RunMomentKind.held);
      expect((bare.avgHr, bare.zone), (null, null));
      final m = of(run(steady, hr: calm), maxKnown: false)!;
      expect((m.avgHr, m.zone), (134, null));
    });

    test('one split 11 s/km off is not held, 10 is', () {
      expect(of(run([330, 330, 330, 330, 330, 341])), isNull);
      expect(of(run([330, 330, 330, 330, 330, 340])), isNotNull);
    });

    test('a fast start, then a slow steady end, is a fade', () {
      expect(of(run([300, 300, 300, 330, 330, 330])), isNull);
    });

    test('nor is 3% slower, on a fast run where that is under 10 s/km', () {
      expect(of(run([240, 240, 240, 248, 248, 248])), isNull);
      expect(of(run([240, 240, 240, 247, 247, 247])), isNotNull);
    });

    test('a rising heart rate is not', () {
      expect(of(run(steady, hr: [150, 155, 158, 160, 163, 166])), isNull);
      expect(
        of(run(steady, hr: [150, 155, 158, 160, 163, 165]))?.kind,
        RunMomentKind.held,
      );
    });

    test('a short stop is fine, a rest is not', () {
      expect(of(run(steady, stopS: {4: 30})), isNotNull);
      expect(of(run(steady, stopS: {4: 180})), isNull);
      // Before the second half it does not help it.
      expect(of(run(steady, stopS: {0: 180})), isNotNull);
    });

    test('nor a run the coach calls a fade', () {
      expect(of(run(steady), fade: 0.03), isNull);
      expect(of(run(steady), fade: 0.029), isNotNull);
    });

    test('nor is a downhill', () {
      final down = [...flat.take(3), ...List.filled(3, const Climb(0, 5))];
      expect(of(run(steady), climbs: down), isNull);
      expect(of(run(steady), climbs: flat), isNotNull);
    });
  });

  group('says nothing', () {
    test('on a short run', () {
      expect(of(run([330, 330, 330])), isNull);
      // Four km in under 20 minutes.
      expect(of(run([290, 290, 290, 290])), isNull);
      expect(of(run([305, 305, 305, 305])), isNotNull);
    });

    test('with weak GPS', () {
      expect(of(run(steady), gps: 0.79), isNull);
      expect(of(run(steady), gps: 0.8), isNotNull);
    });

    test('when the recorder stopped for a while', () {
      expect(of(run(steady, stopS: {1: 30}, gap: true)), isNull);
    });

    test('on an uneven run', () {
      expect(of(run([330, 300, 360, 310, 350, 330])), isNull);
    });
  });

  group('faster', () {
    const quicker = [340, 338, 339, 325, 312, 305];
    test('every split of the second half, on known flat ground', () {
      final m = of(run(quicker), climbs: flat)!;
      expect(m.kind, RunMomentKind.faster);
      expect(m.beforeSecPerKm, closeTo(339, 0.1));
      expect(m.paceSecPerKm, closeTo(314, 0.1));
    });
    test('not when the ground is not known, or drops', () {
      expect(of(run(quicker)), isNull);
      final down = [...flat.take(3), ...List.filled(3, const Climb(0, 5))];
      expect(of(run(quicker), climbs: down), isNull);
    });
    test('not with one slow split in it', () {
      expect(of(run([340, 338, 339, 345, 300, 290]), climbs: flat), isNull);
    });
  });

  group('easy', () {
    // Too uneven to be held, all of it in zone 2.
    const uneven = [340, 330, 335, 350, 332, 345];
    test('most of the time in zones 1 and 2, little drift', () {
      final m = of(run(uneven, hr: calm))!;
      expect(m.kind, RunMomentKind.easy);
      expect(m.easySeconds, uneven.fold<int>(0, (a, b) => a + b));
      expect(m.driftPct!.abs(), lessThanOrEqualTo(5));
      expect((m.from, m.to), (0, 5));
    });
    test('not with a default max heart rate, nor without the drift', () {
      expect(of(run(uneven, hr: calm), maxKnown: false), isNull);
      expect(of(run(uneven, hr: calm), withDrift: false), isNull);
    });
    test('not with over a fifth of it above zone 2', () {
      expect(of(run(uneven, hr: [125, 131, 133, 134, 145, 145])), isNull);
    });
  });
}
