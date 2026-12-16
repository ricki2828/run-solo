import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// A plan started on any day of any week builds. CI runs in UTC, so the
/// spring-forward case (a 23-hour Sunday) is only real on a DST phone.
void main() {
  test('a plan builds from every day of the year', () {
    for (var i = 0; i < 366; i++) {
      expect(
        () => BlockPlanner.build(
          lane: IdentityLane.aerobic,
          perWeek: 3,
          start: DateTime(2026, 1, 1 + i),
        ),
        returnsNormally,
      );
    }
  });
}
