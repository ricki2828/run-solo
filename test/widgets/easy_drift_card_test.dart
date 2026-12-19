import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/widgets/easy_drift_card.dart';

void main() {
  test('line: drift and EF, two lines', () {
    final start = DateTime.utc(2026, 10, 18, 6);
    final run = engine.RunFile(
      id: '00000000-0000-4000-8000-000000000003',
      device: 'test',
      app: 'test',
      start: start,
      end: start.add(const Duration(minutes: 30)),
      tz: 'UTC',
      mode: engine.RunMode.free,
      units: engine.Units.km,
      laps: const [],
      samples: [
        for (var t = 0; t <= 1800; t++)
          engine.Sample(tMs: t * 1000, hr: 130, distM: t * 3.0),
      ],
    );
    final e = engine.EasyRunDrift.of(
      run,
      engine.RunMode.free,
      maxHr: 200,
      maxKnown: true,
      zones: engine.HrZones.percentMax(200),
    )!;
    expect(easyDriftLine(e), 'Drift 0%\nEF 1.38 (24 min at 130 bpm)');
  });
}
