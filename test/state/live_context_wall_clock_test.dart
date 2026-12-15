import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/state/live_context.dart';

import '../helpers.dart';

/// Run dates are the runner's wall clock, so `now` must be too: a run that
/// finished an hour ago counts in every time zone. Synthetic runs only.
final _finished = testNow.subtract(const Duration(hours: 1));

engine.LiveCandidate _cooper(int offsetMin) => engine.LiveCandidate(
  engine.BoardInput(
    runId: 'cooper',
    date: _finished,
    utcOffsetMin: offsetMin,
    mode: engine.RunMode.cooper,
    comparisonKey: engine.ComparisonKey.cooper,
    cooperVo2: 50,
  ),
  const engine.RunDerived(
    bestEfforts: engine.RunBestEfforts(efforts: {}, fromStartSplitsMs: []),
  ),
);

LiveContextSource _source(int offsetMin) => LiveContextSource.prepared(
  [_cooper(offsetMin)],
  now: now,
  utcOffsetMin: offsetMin,
);

void main() {
  for (final (zone, offset) in [('UTC+13', 780), ('UTC-10', -600)]) {
    group(zone, () {
      test('the test just run is the VO2 figure', () {
        expect(_source(offset).vo2Hero()?.sourceLabel, 'Cooper test');
      });

      test('and it scores a lane', () {
        expect(_source(offset).identityScores(), isNotEmpty);
      });
    });
  }
}
