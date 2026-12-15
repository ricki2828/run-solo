import 'dart:async';
import 'dart:isolate';

import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

void main() {
  test('a long route with noisy elevation still builds', () async {
    // Every point is a 10 m vertical excursion, so simplifying by shape
    // alone can never reach the point limit.
    final count = await Isolate.run(
      () => RouteBuilder.build(
        id: 'r',
        name: 'noisy',
        raw: [
          for (var i = 0; i < 4000; i++)
            RoutePoint(-36.8 + i * 0.00005, 174.7, i.isEven ? 0 : 10),
        ],
        source: RouteSource.gpx,
        createdAt: DateTime.utc(2026),
      ).points.length,
    ).timeout(const Duration(seconds: 20));
    expect(count, lessThanOrEqualTo(SavedRoute.maxPoints));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
