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
    // Median of the day medians (72, 48, 56) is 56; of all readings, 70.
    final r = StoreRestingHr.of([
      at(1, 50),
      at(1, 70),
      at(1, 72),
      at(1, 74),
      at(1, 76),
      at(2, 48),
      at(3, 56),
      at(40, 90),
      at(-1, 90),
    ], end)!;
    expect(r.bpm, 56);
    expect(r.days, 3);
    expect(r.first, DateTime(2026, 9, 21));
    expect(r.last, DateTime(2026, 9, 23));
  });

  test('under 5 days is not enough to use', () {
    StoreRestingHr of(int days) =>
        StoreRestingHr.of([for (var d = 1; d <= days; d++) at(d, 50)], end)!;
    expect(of(4).enough, isFalse);
    expect(of(5).enough, isTrue);
  });

  test('the window is exactly 28 days back from the end of the run', () {
    HealthRestingSample back(Duration d) => HealthRestingSample(
      epochMs: end.subtract(d).millisecondsSinceEpoch,
      bpm: 50,
    );
    const window = Duration(days: 28);
    expect(StoreRestingHr.of([back(window)], end)!.days, 1);
    expect(
      StoreRestingHr.of([back(window + const Duration(seconds: 1))], end),
      isNull,
    );
  });

  test('nothing plausible in the window is no reading', () {
    expect(StoreRestingHr.of(const [], end), isNull);
    expect(StoreRestingHr.of([at(40, 50), at(1, 5)], end), isNull);
  });
}
