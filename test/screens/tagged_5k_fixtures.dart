import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// A made-up 5.0 km Free run with a 12 s pause at about 2 km: no clean 5 km.
engine.RunFile pausedFiveK() {
  final base = freeRunFile(
    n: 41,
    start: DateTime.utc(2025, 3, 8, 6),
    seconds: 1452,
    secPerKm: 290,
  );
  const from = 600000, stop = 12000;
  return base.copyWith(
    pauses: const [engine.Span(from + 1, from + stop)],
    samples: [
      for (final s in base.samples)
        s.tMs <= from ? s : s.copyWith(tMs: s.tMs + stop),
    ],
  );
}

/// A clean 5.4 km Free run a week before it, slower.
engine.RunFile plainFiveK() => freeRunFile(
  n: 40,
  start: DateTime.utc(2025, 3, 1, 6),
  seconds: 1700,
  secPerKm: 315,
);

/// 4.6 km: too short to stand for the event without its official time.
engine.RunFile shortRun() => freeRunFile(
  n: 42,
  start: DateTime.utc(2025, 3, 8, 6),
  seconds: 1380,
  secPerKm: 300,
);

AppServices taggedServices() {
  final r = pausedFiveK();
  return fakeServices(
    files: [plainFiveK(), r],
    sidecars: {
      r.id: engine.RunSidecar(runId: r.id)
          .withParkrun(const engine.ParkrunInfo(eventTagged: true)),
    },
  );
}
