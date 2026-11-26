import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// A Trail run keeps its HR by km for the VO2 effort gate (derived v11).
void main() {
  test('wholeHr: whole km then the remainder, round trip through JSON', () {
    // 2.5 km in 25 minutes, 1 Hz samples, HR 150 then 170.
    final samples = [
      for (var t = 0; t <= 1500; t++)
        Sample(tMs: t * 1000, distM: t * 2500 / 1500, hr: t < 750 ? 150 : 170),
    ];
    final spans = LiveFigures.wholeHrOf(samples);
    expect(spans, hasLength(3));
    expect(spans.fold<int>(0, (a, s) => a + s.ms), 1500 * 1000);
    expect(spans.first.hr, closeTo(150, 0.001));
    expect(spans.last.hr, closeTo(170, 0.001));
    final back = LiveFigures.fromJson(LiveFigures(wholeHr: spans).toJson());
    expect(back.wholeHr.map((s) => s.ms), spans.map((s) => s.ms));
    for (var i = 0; i < spans.length; i++) {
      expect(back.wholeHr[i].hr, closeTo(spans[i].hr, 0.05));
    }
  });
}
