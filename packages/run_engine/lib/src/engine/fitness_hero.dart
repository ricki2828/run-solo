import 'dart:math' as math;

import '../model/session_spec.dart';
import '../run_mode.dart';
import 'block_plan.dart';
import 'run_identity.dart';
import 'effort_gate.dart';
import 'effort_note.dart';
import 'event_names.dart';
import 'live_plan.dart';
import 'predictor.dart';
import 'start_target.dart';

/// The Home fitness hero (product call 27-Sep: "VO2 max as the hero,
/// Cooper should be the gold standard for how we measure it but should be
/// updated by other run types").
///
/// Observations feed in from two sources:
/// - every valid Cooper test, at its prime figure (the heat-adjusted
///   estimate when it exists, the raw one otherwise);
/// - every prediction input a run offers (5K / 10K / parkrun best efforts,
///   whole Free or Laps runs of 3 km or more, heat-adjusted time when
///   available), converted with the Daniels-Gilbert VDOT formula.
///
/// Only hard efforts count (26-Nov: "if I'm just doing a pretty cruisey run,
/// don't count that as my new VO2 max"): see [VoEffortGate]. Cooper tests
/// always count; any other observation needs a hard heart rate or, without
/// HR, a VDOT close to a qualifying one. A run that fails the gate is out
/// of the headline, the sparkline, the delta and the race estimates.
///
/// The headline is the best observation in the trailing [windowDays]: a
/// Cooper test sets it when the test is the best evidence, a strong run
/// raises it between tests, and without a new best the figure steps down
/// when the old one leaves the window. The delta compares today's reading
/// with the same rule applied six weeks ago.
class FitnessHero {
  const FitnessHero._({
    required this.vo2,
    required this.raceVdot,
    String? raceSourceLabel,
    DateTime? raceAsOf,
    required this.asOf,
    required this.sourceLabel,
    required this.runId,
    this.deltaVs6wks,
    this.spark = const [],
    this.stale = false,
  }) : raceSourceLabel = raceSourceLabel ?? sourceLabel,
       raceAsOf = raceAsOf ?? asOf;

  /// From [latest]: older than the window.
  final bool stale;

  /// The headline estimate, ml/kg/min, one decimal when shown. A Cooper
  /// test shows its own figure (Cooper's formula).
  final double vo2;

  /// The same reading on the Daniels VDOT scale: what race times, training
  /// paces and the effort gate read (11-Dec). Equal to [vo2] for a run; for
  /// a Cooper test it is [cooperVdot], several points lower, since Cooper's
  /// formula reads the same effort higher than the VDOT race tables do.
  final double raceVdot;

  /// What set [raceVdot] and when (the headline's own unless a better race
  /// reading sits in the window).
  final String raceSourceLabel;
  final DateTime raceAsOf;

  /// The date of the observation that set the headline.
  final DateTime asOf;

  /// What set it: "Cooper test", "5K", "10K", "parkrun", "run", "21K",
  /// "marathon" or "trail run" (counted at its true pace).
  final String sourceLabel;

  /// The run behind this reading; the Home score opens that run.
  final String runId;

  /// Headline minus the same reading six weeks ago; null when either side
  /// has no observation.
  final double? deltaVs6wks;

  /// Every observation in the trailing twelve weeks, oldest first - the
  /// hero sparkline.
  final List<double> spark;

  /// The headline window: the best observation in this many trailing days
  /// is the current reading.
  static const int windowDays = 42;

  /// The reading, or null when no observation sits in the window (the app
  /// shows the baseline prompt).
  static FitnessHero? of(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    EventNames names = EventNames.generic,
    required EffortHr hr,
  }) {
    final obs = _observations(runs, names, hr).obs;
    if (obs.isEmpty) return null;
    final hero = _best(
      obs,
      now.subtract(const Duration(days: windowDays)),
      now,
    );
    if (hero == null) return null;
    // The race reading is the best on the VDOT scale, so a Cooper figure
    // (read higher by its own formula) never beats a better run for paces.
    final race = _best(
      obs,
      now.subtract(const Duration(days: windowDays)),
      now,
      byVdot: true,
    )!;
    final prior = _best(
      obs,
      now.subtract(const Duration(days: windowDays * 2)),
      now.subtract(const Duration(days: windowDays)),
    );
    return FitnessHero._(
      vo2: hero.vo2,
      raceVdot: race.vdot,
      raceSourceLabel: race.label,
      raceAsOf: race.date,
      asOf: hero.date,
      sourceLabel: hero.label,
      runId: hero.runId,
      deltaVs6wks: prior == null ? null : hero.vo2 - prior.vo2,
      spark: [
        for (final o in obs)
          if (o.date.isAfter(
            now.subtract(const Duration(days: windowDays * 2)),
          ))
            o.vo2,
      ],
    );
  }

  /// The VO2 figure to carry (the race times card, the Home line, the
  /// server): the most recent qualifying observation, a Cooper test or a hard
  /// effort, however old; one run's best when it offers several. Not the best
  /// of a window, so a newer effort always moves it. Null only when none has
  /// ever qualified.
  static FitnessHero? latest(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    EventNames names = EventNames.generic,
    required EffortHr hr,
  }) {
    final obs = [
      for (final o in _observations(runs, names, hr).obs)
        if (o.date.isBefore(now)) o,
    ];
    if (obs.isEmpty) return null;
    var hero = obs.last;
    for (final o in obs) {
      if (o.runId == hero.runId && o.vo2 > hero.vo2) hero = o;
    }
    return FitnessHero._(
      vo2: hero.vo2,
      raceVdot: hero.vdot,
      asOf: hero.date,
      sourceLabel: hero.label,
      runId: hero.runId,
      // The same edge [of] uses: stale means [of] would not see it.
      stale: hero.date.isBefore(now.subtract(const Duration(days: windowDays))),
    );
  }

  /// Race-equivalent seconds over [metres] for this figure ([raceVdot], never a
  /// Cooper figure), or null when the pace tables cannot place it.
  double? raceSeconds(double metres) {
    final pace = BlockPaces.race(raceVdot, metres);
    return pace == null ? null : pace * metres / 1000;
  }

  /// "Cooper test on 27 Sep, 9 weeks ago": where a carried target or time
  /// comes from. No age while the reading is still fresh.
  String carriedFrom(DateTime now) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '$sourceLabel on ${asOf.day} ${months[asOf.month - 1]}'
        '${stale ? ', ${ageText(asOf, now)}' : ''}';
  }

  /// "Cooper test on 27 Sep": [carriedFrom] without the age, which is what
  /// the server keeps as a goal's source (letters, digits, spaces, dots).
  String get carriedSource {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '$sourceLabel on ${asOf.day} ${months[asOf.month - 1]}';
  }

  /// A Cooper test VO2 (Cooper's 1968 formula, metres minus 504.9 over 44.73) on
  /// the VDOT scale: the distance it stands for, run in 12 minutes, through
  /// [vdot]. A heat-adjusted figure converts the same way.
  static double cooperVdot(double cooperVo2) =>
      vdot(cooperVo2 * 44.73 + 504.9, 12 * 60000);

  /// "10 weeks ago", "6 months ago": the age label on a [stale] reading.
  static String ageText(DateTime asOf, DateTime now) {
    final days = now.difference(asOf).inDays;
    if (days < 182) return '${days ~/ 7} weeks ago';
    return '${days ~/ 30} months ago';
  }

  static _Obs? _best(
    List<_Obs> obs,
    DateTime from,
    DateTime to, {
    bool byVdot = false,
  }) {
    _Obs? best;
    for (final o in obs) {
      if (o.date.isBefore(from) || !o.date.isBefore(to)) continue;
      final v = byVdot ? o.vdot : o.vo2;
      if (best == null || v > (byVdot ? best.vdot : best.vo2)) best = o;
    }
    return best;
  }

  /// Only road runs and tests may set VO2 (3-Dec): a trail or treadmill run
  /// never does, and is no pace reference for the gate either. A session on
  /// the belt is a treadmill run too ([BoardInput.onBelt]).
  static bool setsVo2(LiveCandidate c) =>
      c.input.mode != RunMode.trail &&
      c.input.mode != RunMode.treadmill &&
      !c.input.onBelt;

  /// The prediction inputs that pass the effort gate: what the race-time
  /// estimates, the Home ESTIMATED TIMES and the Start targets read, so an
  /// easy run never predicts slow race times.
  static List<PredictionInput> qualifyingInputs(
    Iterable<LiveCandidate> runs, {
    required EffortHr hr,
  }) => [
    for (final o in _observations(runs, EventNames.generic, hr).obs) ?o.input,
  ];

  /// The run-detail line for each run whose every VO2 reading failed the
  /// effort gate: "Easy effort: not used for VO2" only when its heart rate
  /// says so. Without that it is "slower than a recent hard run", or "No
  /// heart rate: not used for VO2 yet" with no hard reading to compare with.
  /// Runs that counted, and Cooper tests, are absent.
  static Map<String, String> gateNotes(
    Iterable<LiveCandidate> runs, {
    required EffortHr hr,
  }) {
    final r = _observations(runs, EventNames.generic, hr);
    return {
      // Trail and treadmill runs long enough to have counted say why not.
      for (final c in runs)
        if (!setsVo2(c) && c.input.runDistanceM >= Predictor.minInputM)
          c.input.runId: c.input.mode == RunMode.trail
              ? trailNote
              : treadmillNote,
      for (final id in r.offered.difference(r.counted))
        id: !hr.usable && r.withHr.contains(id)
            ? needMaxHrNote
            : r.easy.contains(id)
            ? easyNote
            : r.slower.contains(id)
            ? slowerNote
            : noHrNote,
    };
  }

  /// The runs the lines may call "easy": left out by the gate on their own
  /// heart rate (never a run without HR), and not the run whose [EffortNote]
  /// already says why it did not count (paused, GPS dropped).
  static Set<String> easyRunIds(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    required EffortHr hr,
  }) {
    final r = _observations(runs, EventNames.generic, hr);
    final noted = EffortNote.latest(runs, now: now)?.runId;
    return {
      for (final id in r.easy.difference(r.counted))
        if (id != noted) id,
    };
  }

  /// Runs left out as easy on their own heart rate (a jog by HR), and not
  /// counted for any other reading: never a race target (11-Dec). A run
  /// without HR, or with no usable max HR, is never in it.
  static Set<String> hrEasyRunIds(
    Iterable<LiveCandidate> runs, {
    required EffortHr hr,
  }) {
    final r = _observations(runs, EventNames.generic, hr);
    return r.easy.difference(r.counted);
  }

  /// Windows (run and source kind) the gate rules out as easy on evidence:
  /// HR says easy, or (no HR) clearly slower than a recent hard reading. One
  /// window is judged on its own HR, never on its run's other readings. A
  /// window with no HR and nothing to compare with is not in it (no evidence
  /// either way), unlike [qualifyingInputs] which leaves it out.
  static Set<(String, PredictionSourceKind)> easyByEvidenceWindows(
    Iterable<LiveCandidate> runs, {
    required EffortHr hr,
  }) => _observations(runs, EventNames.generic, hr).excluded;

  static const String trailNote = 'Trail run: not used for VO2';
  static const String treadmillNote = 'Treadmill: not used for VO2';
  static const String easyNote = 'Easy effort: not used for VO2';
  static const String slowerNote =
      'Slower than a recent hard run: not used for VO2';
  static const String noHrNote = 'No heart rate: not used for VO2 yet';
  static const String needMaxHrNote =
      'Add your age or max HR to use heart rate for VO2';

  static ({
    List<_Obs> obs,
    Set<String> offered,
    Set<String> counted,
    Set<String> easy,
    Set<String> slower,
    Set<String> withHr,
    Set<(String, PredictionSourceKind)> excluded,
  })
  _observations(Iterable<LiveCandidate> runs, EventNames names, EffortHr hr) {
    final out = <_Obs>[];
    final offered = <String>{};
    for (final c in runs) {
      final raw = c.input.cooperVo2;
      if (c.input.comparisonKey == ComparisonKey.cooper && raw != null) {
        final prime = c.input.cooperVo2Adj ?? raw;
        out.add(
          _Obs(
            RunIdentity.localStart(c.input.date, c.input.utcOffsetMin),
            prime,
            'Cooper test',
            c.input.runId,
            cooper: true,
            vdot: cooperVdot(prime),
          ),
        );
      }
    }
    for (final i in predictionInputsOf(runs.where(setsVo2))) {
      out.add(
        _Obs(
          i.date,
          vdot(i.distanceM, i.effectiveMs),
          _label(i.kind, names),
          i.runId,
          avgHr: i.avgHr,
          hrSpans: i.hrSpans,
          input: i,
        ),
      );
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    for (final o in out) {
      if (!o.cooper) offered.add(o.runId);
    }
    final verdicts = VoEffortGate.judge(out, hr);
    final kept = <_Obs>[];
    // Left out as easy by HR, or (no HR) as slower than a recent hard one.
    final easy = <String>{}, slower = <String>{};
    final excluded = <(String, PredictionSourceKind)>{};
    for (var i = 0; i < out.length; i++) {
      switch (verdicts[i]) {
        case EffortVerdict.counts:
          kept.add(out[i]);
        case EffortVerdict.easy:
          final byHr = VoEffortGate.hardByHr(out[i], hr) != null;
          if (out[i].input case final inp?) {
            excluded.add((out[i].runId, inp.kind));
          }
          (byHr ? easy : slower).add(out[i].runId);
        case EffortVerdict.noReference:
          break;
      }
    }
    return (
      obs: kept,
      offered: offered,
      counted: {for (final o in kept) o.runId},
      easy: easy,
      slower: slower,
      excluded: excluded,
      withHr: {
        for (final o in out)
          if (!o.cooper && (o.avgHr != null || o.hrSpans.isNotEmpty)) o.runId,
      },
    );
  }

  static String _label(PredictionSourceKind kind, EventNames names) =>
      switch (kind) {
        PredictionSourceKind.bestEffort5k => '5K',
        PredictionSourceKind.bestEffort10k => '10K',
        PredictionSourceKind.parkrun => names.parkrun,
        PredictionSourceKind.wholeRun => 'run',
        PredictionSourceKind.bestEffortHalf => '21K',
        PredictionSourceKind.bestEffortMarathon => 'marathon',
      };

  /// Daniels-Gilbert VDOT for an even effort: the velocity in m/min and
  /// duration in minutes give the oxygen cost over the fraction of VO2max
  /// a runner sustains for that duration.
  static double vdot(double distanceM, int elapsedMs) {
    final t = elapsedMs / 60000.0;
    final v = distanceM / t;
    final cost = -4.60 + 0.182258 * v + 0.000104 * v * v;
    final fraction =
        0.8 +
        0.1894393 * math.exp(-0.012778 * t) +
        0.2989558 * math.exp(-0.1932605 * t);
    return cost / fraction;
  }
}

class _Obs implements EffortEvidence {
  const _Obs(
    this.date,
    this.vo2,
    this.label,
    this.runId, {
    this.cooper = false,
    this.avgHr,
    this.hrSpans = const [],
    this.input,
    double? vdot,
  }) : vdot = vdot ?? vo2;
  @override
  final DateTime date;
  final double vo2;
  final String label;
  final String runId;
  @override
  final bool cooper;
  @override
  final double? avgHr;
  @override
  final List<HrSpan> hrSpans;

  /// [vo2] on the VDOT scale (differs only for a Cooper test).
  final double vdot;

  /// The gate compares on the VDOT scale, so a Cooper test does not set a
  /// bar its own effort would not meet on a road run.
  @override
  double get vdotValue => vdot;

  /// The prediction input behind this reading (null for Cooper and Trail).
  final PredictionInput? input;
}
