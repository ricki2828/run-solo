import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/resting_hr.dart';

void main() {
  final end = DateTime(2026, 9, 24, 7);
  HealthRestingSample at(int daysBack, int bpm) => HealthRestingSample(
    epochMs: end.subtract(Duration(days: daysBack)).millisecondsSinceEpoch,
    bpm: bpm,
  );

  test('median of daily medians over the 28 days ending with the run', () {
    final r = StoreRestingHr.of([
      at(1, 50),
      at(1, 52),
      at(1, 70),
      at(2, 48),
      at(3, 56),
      at(40, 90),
      at(-1, 90),
    ], end)!;
    expect(r.bpm, 52);
    expect(r.days, 3);
    expect(r.first, DateTime(2026, 9, 21));
    expect(r.last, DateTime(2026, 9, 23));
  });

  test('nothing plausible in the window is no reading', () {
    expect(StoreRestingHr.of(const [], end), isNull);
    expect(StoreRestingHr.of([at(40, 50), at(1, 5)], end), isNull);
  });
}
