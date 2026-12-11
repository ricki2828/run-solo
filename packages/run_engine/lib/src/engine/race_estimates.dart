import '../model/run_file.dart';
import 'effort_gate.dart';
import 'event_names.dart';
import 'fitness_hero.dart';
import 'predictor.dart';
import 'start_target.dart';
import 'live_plan.dart';

/// One distance on the Progress race-times table: a time and range, or the
/// reason there is none.
class RaceEstimateRow {
  const RaceEstimateRow._({
    required this.label,
    required this.metres,
    this.time,
    this.range,
    this.source,
    this.whyNot,
    this.seconds,
  });

  final String label;
  final double metres;

  /// "24:30" or "1:52:10"; null when there is no estimate.
  final String? time;

  /// "24:10 to 24:55".
  final String? range;

  /// "From your 5K on 12 Sep", plus " · flat, cool day" when the run was
  /// taken to True Pace.
  final String? source;

  /// Why there is no time: "Needs a run of 10 km or more in the last 6 weeks."
  final String? whyNot;
  final double? seconds;

  bool get hasTime => time != null;

  /// "Estimated 5K 24:30 (24:10 to 24:55)" for a screen reader.
  String get semantics => hasTime
      ? 'Estimated $label $time${range == null ? '' : ' ($range)'}'
      : '$label: $whyNot';
}

/// Race times (5K, 10K, half, marathon) and the VO2 reading, on True Pace
/// (hills and heat out: a flat, cool day), from the runner's best recent run.
///
/// 5K and 10K are the Home card's prediction. The half and marathon need a
/// run of at least [longInputM] in the last 6 weeks and use the wider-band
/// exponents the Goal target uses beyond 10 km ([GoalTarget.exponentsFor]),
/// so the three screens never disagree. VO2 is the fitness hero's.
class RaceEstimates {
  const RaceEstimates._({
    required this.rows,
    this.vo2,
    this.vo2Age,
    this.aerobicNote,
  });

  /// Set when [vo2] is not the figure the AEROBIC score is built on (the
  /// best of the window against the latest reading).
  final String? aerobicNote;

  static const String aerobicBestLine =
      'Aerobic uses your best run in the last 6 weeks.';

  /// The age of a [vo2] older than the window ("10 weeks ago"), else null.
  final String? vo2Age;

  final List<RaceEstimateRow> rows;
  final FitnessHero? vo2;

  /// Half and marathon only count a run this long.
  static const double longInputM = GoalTarget.minLongInputM;

  static const String shortWhyNot =
      'Needs a run of 3 km or more in the last 6 weeks.';
  static const String longWhyNot = 'Needs a run of 10 km or more.';

  /// The effort gate left out every run that would have given a time.
  static const String easyShortWhyNot =
      'Easy runs do not count. Needs a hard effort of 3 km or more in the '
      'last 6 weeks.';
  static const String easyLongWhyNot =
      'Easy runs do not count. Needs a hard effort of 10 km or more.';

  /// The same, when no left-out run can fairly be called easy.
  static const String hardShortWhyNot =
      'Needs a hard effort of 3 km or more in the last 6 weeks.';
  static const String hardLongWhyNot = 'Needs a hard effort of 10 km or more.';

  /// The method, shown in the detail view only (research-based wording).
  static const List<String> method = [
    'Times come from your best run in the last 6 weeks (3 km or more), '
        'taken to true pace: hills and heat out, so they are for a flat, cool '
        'day. The Riegel formula stretches that run to each distance, and the '
        'range covers how differently runners fade.',
    'Half and marathon need a run of 10 km or more, at any age. With '
        'nothing recent, times come from your latest qualifying run and say '
        'how old it is. The marathon is the least reliable: most people fade '
        'more than the formula allows.',
    'VO2 max is an estimate from the same runs with the Daniels-Gilbert '
        'formula, and a 12-minute test counts when it is your best. Easy runs '
        'do not count: a run needs a hard heart rate, or a pace close to a '
        'recent hard one. A lab or a watch will give different numbers. '
        'Research-based, not a promise.',
  ];

  static const double _halfM = 21097.5;
  static const double _marathonM = 42195;

  static RaceEstimates of(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    EventNames names = EventNames.generic,
    required EffortHr hr,
  }) {
    // Only hard efforts predict race times (the VO2 effort gate).
    final inputs = FitnessHero.qualifyingInputs(runs, hr: hr);
    final all = predictionInputsOf(runs.where(FitnessHero.setsVo2));
    final predictor = Predictor(names: names);
    final since = DateTime(now.year, now.month, now.day - Predictor.windowDays);
    final recent = [
      for (final i in inputs)
        if (i.distanceM >= Predictor.minInputM &&
            !DateTime(i.date.year, i.date.month, i.date.day).isBefore(since) &&
            !i.date.isAfter(now))
          i,
    ];
    // Recent runs as run (jogs by HR out): used for a row only when no hard
    // effort gives it a time (11-Dec: recent runs beat an old reading).
    final realRecent = [
      for (final i in StartTarget.realInputs(runs, now: now, hr: hr))
        if (i.distanceM >= Predictor.minInputM &&
            !DateTime(i.date.year, i.date.month, i.date.day).isBefore(since))
          i,
    ];
    final easyIds = FitnessHero.easyRunIds(runs, now: now, hr: hr);
    // Runs in the window that only the gate left out.
    bool gated(bool Function(PredictionInput) test) =>
        all.any(
          (i) =>
              test(i) &&
              i.distanceM >= Predictor.minInputM &&
              !DateTime(
                i.date.year,
                i.date.month,
                i.date.day,
              ).isBefore(since) &&
              !i.date.isAfter(now),
        ) &&
        !recent.any(test);
    bool easy(PredictionInput i) => easyIds.contains(i.runId);
    String shortWhy() => gated(easy)
        ? easyShortWhyNot
        : gated((_) => true)
        ? hardShortWhyNot
        : shortWhyNot;
    RaceEstimateRow short(PredictionTarget t, String label) {
      final p =
          predictor.predict(t, inputs, now: now) ??
          predictor.predict(t, realRecent, now: now);
      if (p == null) {
        return RaceEstimateRow._(
          label: label,
          metres: t.metres,
          whyNot: shortWhy(),
        );
      }
      final one =
          Prediction.clock(p.lowSeconds) == Prediction.clock(p.highSeconds);
      return RaceEstimateRow._(
        label: label,
        metres: t.metres,
        seconds: p.seconds,
        time: Prediction.clock(p.seconds),
        range: one ? null : p.band,
        source: HomeEstimates.homeSourceLine(p),
      );
    }

    RaceEstimateRow long(String label, double metres) {
      List<PredictionInput> longOf(List<PredictionInput> from) => [
        for (final i in from)
          if (i.distanceM >= longInputM) i,
      ];
      final hardPool = longOf(recent);
      final pool = hardPool.isNotEmpty ? hardPool : longOf(realRecent);
      if (pool.isEmpty) {
        bool far(PredictionInput i) => i.distanceM >= longInputM;
        return RaceEstimateRow._(
          label: label,
          metres: metres,
          whyNot: recent.isEmpty
              ? shortWhy()
              : gated((i) => far(i) && easy(i))
              ? easyLongWhyNot
              : gated(far)
              ? hardLongWhyNot
              : longWhyNot,
        );
      }
      final (e, lo, hi) = GoalTarget.exponentsFor(metres);
      PredictionInput? best;
      double? bestT;
      for (final i in pool) {
        final t = Predictor.riegel(
          i.effectiveMs / 1000,
          i.distanceM,
          metres,
          e,
        );
        if (bestT == null || t < bestT - 1e-9) {
          best = i;
          bestT = t;
        }
      }
      final t1 = best!.effectiveMs / 1000;
      final a = Predictor.riegel(t1, best.distanceM, metres, lo);
      final b = Predictor.riegel(t1, best.distanceM, metres, hi);
      final low = a < b ? a : b, high = a < b ? b : a;
      final p = Prediction(
        target: PredictionTarget.k10,
        seconds: bestT!,
        lowSeconds: low,
        highSeconds: high,
        source: best,
        units: Units.km,
        names: names,
      );
      return RaceEstimateRow._(
        label: label,
        metres: metres,
        seconds: bestT,
        time: Prediction.clock(bestT),
        range: '${Prediction.clock(low)} to ${Prediction.clock(high)}',
        source: HomeEstimates.homeSourceLine(p),
      );
    }

    final reading = FitnessHero.latest(runs, now: now, names: names, hr: hr);
    // No time from the window: the latest reading still gives one (race
    // equivalence), labelled with where it came from. Half and marathon only
    // for a runner who has run long enough at some point.
    RaceEstimateRow carried(RaceEstimateRow row) {
      if (row.hasTime || reading == null) return row;
      if (row.metres > PredictionTarget.k10.metres &&
          !inputs.any((i) => i.distanceM >= longInputM) &&
          !realRecent.any((i) => i.distanceM >= longInputM)) {
        // A long run unlocks these at any age, so "in the last 6 weeks"
        // would be wrong: what is missing is a long run, ever.
        return RaceEstimateRow._(
          label: row.label,
          metres: row.metres,
          whyNot: row.whyNot == easyLongWhyNot || row.whyNot == hardLongWhyNot
              ? row.whyNot
              : longWhyNot,
        );
      }
      final seconds = reading.raceSeconds(row.metres);
      if (seconds == null) return row;
      return RaceEstimateRow._(
        label: row.label,
        metres: row.metres,
        seconds: seconds,
        time: Prediction.clock(seconds),
        source: 'From your ${reading.carriedFrom(now)}',
      );
    }

    final best = FitnessHero.of(runs, now: now, names: names, hr: hr);
    return RaceEstimates._(
      vo2: reading,
      aerobicNote:
          best == null ||
              reading == null ||
              (best.vo2 - reading.vo2).abs() < 0.05
          ? null
          : aerobicBestLine,
      vo2Age: reading == null || !reading.stale
          ? null
          : FitnessHero.ageText(reading.asOf, now),
      rows: [
        carried(short(PredictionTarget.k5, '5K')),
        carried(short(PredictionTarget.k10, '10K')),
        carried(long('Half', _halfM)),
        carried(long('Marathon', _marathonM)),
      ],
    );
  }

  /// Nothing to show at all: no run to estimate from and no VO2.
  bool get isEmpty => vo2 == null && rows.every((r) => !r.hasTime);

  RaceEstimateRow row(String label) => rows.firstWhere((r) => r.label == label);

  /// "VO2 max 47.3", with how it was set.
  String? get vo2Text => vo2 == null
      ? null
      : 'VO2 max ${vo2!.vo2.toStringAsFixed(1)}${vo2!.stale ? ' (rough)' : ''}';

  /// The Home line: only what the Home table does not already show (the
  /// half and marathon when there is a long enough run), or null with
  /// neither. VO2 has its own tile on Home.
  String? get homeLine {
    final parts = [
      for (final r in rows)
        if (r.hasTime && (r.label == 'Half' || r.label == 'Marathon'))
          '${r.label} ${r.time}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}
