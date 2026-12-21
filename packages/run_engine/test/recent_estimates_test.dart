import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// Home and race-card times come from the runner's recent runs, as run, when
/// no run counts as hard (11-Dec), not from an old or Cooper reading.
/// Synthetic figures only.
void main() {
  final now = DateTime(2026, 9, 26, 9);
  DateTime daysAgo(int d) => now.subtract(Duration(days: d)).toLocal();
  const names = EventNames(parkrun: 'parkrun');

  LiveCandidate cooper(String id, int days, double vo2) => LiveCandidate(
    BoardInput(
      runId: id,
      date: daysAgo(days).toUtc(),
      mode: RunMode.cooper,
      comparisonKey: ComparisonKey.cooper,
      efforts: const {},
      cooperVo2: vo2,
      heatFraction: 0,
    ),
    const RunDerived(
      bestEfforts: RunBestEfforts(efforts: {}, fromStartSplitsMs: []),
    ),
  );

  // No heart rate: the effort gate cannot judge it, so it never counts as
  // hard.
  LiveCandidate run(
    String id,
    int days,
    BestEffortDistance d,
    int seconds, {
    double? avgHr,
  }) {
    final e = RunBestEfforts(
      efforts: {
        d: BestEffort(
          distance: d,
          elapsedMs: seconds * 1000,
          startMs: 0,
          startOffsetM: 0,
          splitsMs: const [],
          avgHr: avgHr,
        ),
      },
      fromStartSplitsMs: const [],
    );
    return LiveCandidate(
      BoardInput(
        runId: id,
        date: daysAgo(days).toUtc(),
        mode: RunMode.free,
        efforts: e.efforts,
        heatFraction: 0,
      ),
      RunDerived(bestEfforts: e),
    );
  }

  LiveCandidate fiveK(String id, int days, int seconds, {double? avgHr}) =>
      run(id, days, BestEffortDistance.k5, seconds, avgHr: avgHr);

  String time(int seconds) => Prediction.clock(seconds.toDouble());

  group('no run counts as hard: Home estimates', () {
    final runs = [
      cooper('c', 30, 56.0),
      fiveK('a', 12, 1680),
      fiveK('b', 5, 1620),
    ];

    test('the 5K is the fastest recent 5K, not the Cooper reading', () {
      final h = HomeEstimates.of(
        runs,
        now: now,
        names: names,
        hr: EffortHr.none,
      );
      expect(h.rows.map((r) => r.label), contains('5K'));
      expect(h.rows.firstWhere((r) => r.label == '5K').time, time(1620));
      expect(h.sourceLines.first, startsWith('From your 5K on '));
    });

    test('a jog by heart rate is still never an estimate', () {
      const hr = EffortHr(190);
      final h = HomeEstimates.of(
        [fiveK('jog', 3, 1500, avgHr: 130)],
        now: now,
        names: names,
        hr: hr,
      );
      expect(h.rows, isEmpty);
    });
  });

  group('no run counts as hard: race card', () {
    test('5K and 10K come from the recent 5K', () {
      final r = RaceEstimates.of(
        [cooper('c', 30, 56.0), fiveK('b', 5, 1620)],
        now: now,
        hr: EffortHr.none,
      );
      expect(r.row('5K').time, time(1620));
      expect(r.row('5K').source, startsWith('From your 5K on '));
      final ten = Predictor.riegel(1620, 5000, 10000, Predictor.exponent);
      expect(r.row('10K').time, time(ten.round()));
    });

    test('half comes from a recent 10K, and needs one', () {
      final no10 = RaceEstimates.of(
        [cooper('c', 30, 56.0), fiveK('b', 5, 1620)],
        now: now,
        hr: EffortHr.none,
      );
      expect(no10.row('Half').hasTime, isFalse);
      final with10 = RaceEstimates.of(
        [run('t', 6, BestEffortDistance.k10, 3480)],
        now: now,
        hr: EffortHr.none,
      );
      expect(with10.row('Half').hasTime, isTrue);
      expect(with10.row('Half').source, startsWith('From your 10K on '));
    });

    test('half with only a recent 5K says it needs a long run', () {
      final r = RaceEstimates.of(
        [fiveK('b', 5, 1620)],
        now: now,
        hr: EffortHr.none,
      );
      expect(r.row('5K').hasTime, isTrue);
      expect(r.row('Half').whyNot, RaceEstimates.longWhyNot);
      expect(r.row('Marathon').whyNot, RaceEstimates.longWhyNot);
    });

    test('a hard 5K and a long no-HR jog never mix: no half from the jog', () {
      const hr = EffortHr(190);
      final r = RaceEstimates.of(
        [
          fiveK('hard', 5, 1500, avgHr: 178),
          run('long', 4, BestEffortDistance.k10, 4200),
        ],
        now: now,
        hr: hr,
      );
      expect(r.row('5K').hasTime, isTrue);
      expect(r.row('Half').hasTime, isFalse);
      expect(r.row('Half').whyNot, RaceEstimates.steadyLongWhyNot);
      expect(r.row('Marathon').whyNot, RaceEstimates.steadyLongWhyNot);
    });
  });

  group(
    'each row says how it was found (the hero compares like with like)',
    () {
      test('no hard run: as run, from the run it came from', () {
        final h = HomeEstimates.of(
          [fiveK('a', 12, 1680), fiveK('b', 5, 1620)],
          now: now,
          names: names,
          hr: EffortHr.none,
        );
        final five = h.rows.firstWhere((r) => r.label == '5K');
        expect(five.basis, HomeEstimateBasis.asRun);
        expect(five.sourceRunId, 'b');
      });

      test('nothing to predict from: the carried reading, no source run', () {
        final h = HomeEstimates.of(
          [cooper('c', 30, 56.0)],
          now: now,
          names: names,
          hr: EffortHr.none,
        );
        expect(h.rows, isNotEmpty);
        for (final r in h.rows) {
          expect(r.basis, HomeEstimateBasis.carried);
          expect(r.sourceRunId, isNull);
        }
      });
    },
  );
}
