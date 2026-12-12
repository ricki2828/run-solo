import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/home_hero_data.dart';

engine.HomeEstimateRow row(
  String label,
  String time, {
  String? run = 'now',
  engine.HomeEstimateBasis? basis = engine.HomeEstimateBasis.hardEffort,
}) => engine.HomeEstimateRow(
  label: label,
  time: time,
  semantics: 'Estimated $label $time',
  basis: basis,
  sourceRunId: run,
);

engine.HomeEstimateRow old(
  String label,
  String time, {
  String? run = 'then',
  engine.HomeEstimateBasis? basis = engine.HomeEstimateBasis.hardEffort,
}) => row(label, time, run: run, basis: basis);

void main() {
  test('clocks read as seconds; anything else is null', () {
    expect(clockSeconds('23:03'), 23 * 60 + 3);
    expect(clockSeconds('1:02:03'), 3723);
    expect(clockSeconds('23:63'), isNull);
    expect(clockSeconds('soon'), isNull);
    expect(clockSeconds('23'), isNull);
  });

  test('a gap reads as a clock, no sign', () {
    expect(clockGap(-38), '0:38');
    expect(clockGap(65), '1:05');
    expect(clockGap(3723), '1:02:03');
  });

  test('the duel pairs the same distance, then and now', () {
    final d = raceDuel(
      [row('5K', '23:03'), row('10K', '48:23')],
      [old('10K', '50:01'), old('5K', '23:41')],
    )!;
    expect(d.label, '5K');
    expect(d.thenText, '23:41');
    expect(d.changeSeconds, -38);
  });

  test('then had no estimate for that distance: no Then', () {
    final d = raceDuel([row('5K', '23:03')], [old('10K', '50:01')])!;
    expect(d.thenText, isNull);
    expect(d.changeSeconds, isNull);
    expect(raceDuel([row('5K', '23:03')], const [])!.thenSeconds, isNull);
  });

  group('a Then only when the two are a change in fitness', () {
    Object? thenOf(engine.HomeEstimateRow now, engine.HomeEstimateRow then) =>
        raceDuel([now], [then])!.thenText;

    test('same basis, different runs: a Then', () {
      expect(thenOf(row('5K', '23:03'), old('5K', '23:41')), '23:41');
      const asRun = engine.HomeEstimateBasis.asRun;
      expect(
        thenOf(
          row('5K', '23:03', basis: asRun),
          old('5K', '23:41', basis: asRun),
        ),
        '23:41',
      );
    });

    test('a carried reading on either side: no Then', () {
      const carried = engine.HomeEstimateBasis.carried;
      expect(
        thenOf(
          row('5K', '23:03', basis: carried, run: null),
          old('5K', '23:41'),
        ),
        isNull,
      );
      expect(
        thenOf(
          row('5K', '23:03'),
          old('5K', '23:41', basis: carried, run: null),
        ),
        isNull,
      );
    });

    test('one run judged two ways: no Then', () {
      // A hard 5K before the window, nothing since: as run now, hard then.
      expect(
        thenOf(
          row('5K', '23:03', run: 'a', basis: engine.HomeEstimateBasis.asRun),
          old('5K', '23:41', run: 'a'),
        ),
        isNull,
      );
      expect(
        thenOf(row('5K', '23:03', run: 'a'), old('5K', '23:03', run: 'a')),
        isNull,
      );
      expect(
        thenOf(
          row('5K', '23:03', basis: engine.HomeEstimateBasis.asRun),
          old('5K', '23:41'),
        ),
        isNull,
      );
    });

    test('rows that do not say how they were found: no Then', () {
      expect(
        thenOf(
          row('5K', '23:03', basis: null),
          old('5K', '23:41', basis: null),
        ),
        isNull,
      );
      expect(
        thenOf(row('5K', '23:03', run: null), old('5K', '23:41', run: null)),
        isNull,
      );
    });
  });

  test('the week columns read each day by name, then the usual', () {
    String km(double m) => '${(m / 1000).toStringAsFixed(1)} km';
    // Thursday 24 Sep 2026: the week runs Friday to Thursday.
    expect(
      weekColumnsLabel(
        [6.2, 0, 11.8, 0, 5.4, 0, 0],
        DateTime(2026, 9, 24),
        3.7,
        km,
      ),
      'Daily distance, last 7 days: Friday 6.2 km, Saturday rest, '
      'Sunday 11.8 km, Monday rest, Tuesday 5.4 km, Wednesday rest, '
      'Thursday rest. Daily usual 3.7 km.',
    );
  });

  test('no estimate now: no duel', () {
    expect(raceDuel(const [], [row('5K', '23:41')]), isNull);
  });

  test('the lookback is the VO2 window, said in weeks', () {
    expect(raceLookback.inDays, engine.FitnessHero.windowDays);
    expect(raceLookbackLabel, '6 WK AGO');
  });
}
