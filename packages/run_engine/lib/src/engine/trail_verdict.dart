import '../model/run_file.dart';
import '../model/trail_override.dart';
import 'format.dart';
import 'true_pace.dart';
import 'route_match.dart';

/// What the same-trail verdict and the trail boards read about one Trail run.
/// Built from the index row alone, never from a run file. [start] is the
/// start as the runner lived it (the local date).
class TrailRunFacts {
  const TrailRunFacts({
    required this.id,
    required this.start,
    required this.movingMs,
    required this.distanceM,
    this.climbM,
    this.gradeFactor,
    this.heatFactor = 1,
    this.route,
    this.place,
    this.street,
    this.trailMode = true,
    this.override,
  });

  final String id;
  final DateTime start;
  final int movingMs;
  final double distanceM;
  final double? climbM;

  /// The whole run's hills factor ([TruePace]; 1 for GPS-only elevation);
  /// null without elevation, which leaves a first-time trail run with no
  /// verdict.
  final double? gradeFactor;

  /// The whole run's heat factor (1 without weather or on a cool day).
  final double heatFactor;
  final RouteSignature? route;
  final String? place;
  final String? street;

  /// A Trail-mode run. A Free-mode run with a route groups with the runs it
  /// matches (its boards, its verdicts, the in-run ghost) like any other, but
  /// is not a trail run for the effort fallback.
  final bool trailMode;

  /// The runner's own call (split out of, or joined to, a trail). Honoured
  /// before any route match by [Trails.group], and so by every board, verdict,
  /// ghost and companion block built from the grouping.
  final TrailOverride? override;

  TruePaceFactors get factors =>
      TruePaceFactors(grade: gradeFactor ?? 1, heat: heatFactor);

  /// The actual moving pace, s/km.
  double get rawPaceSecPerKm => movingMs / distanceM;

  /// TRUE PACE, s/km (flat ground, cool day); null without elevation.
  double? get truePaceSecPerKm =>
      gradeFactor == null ? null : factors.apply(rawPaceSecPerKm);

  /// Moving time with the heat taken out, ms. The same trail has the same
  /// hills every time, so a same-trail comparison only needs the heat.
  int get heatAdjustedMovingMs => (movingMs * heatFactor).round();

  /// Heat-adjusted moving time as if the run had covered [refDistanceM] at
  /// the same pace. "Same trail" allows lengths 10% apart, so raw time would
  /// call a shorter run faster; this is the like-for-like number.
  ///
  /// Whole seconds, so a displayed time and a displayed gap always agree
  /// (the clock floors).
  int normalisedMs(double refDistanceM) =>
      _over(heatAdjustedMovingMs, refDistanceM);

  int _over(int ms, double refDistanceM) => distanceM <= 0
      ? ms
      : (ms * refDistanceM / distanceM / 1000).round() * 1000;

  /// [normalisedMs] with the heat left in: the actual pace over
  /// [refDistanceM].
  int actualMs(double refDistanceM) => _over(movingMs, refDistanceM);
}

/// Runs that went the same way round the same trail, oldest first. The
/// earliest run is the anchor every later run is matched against, so a trail
/// never drifts as more runs join it.
class TrailGroup {
  const TrailGroup({
    required this.key,
    required this.name,
    required this.runs,
    this.anchorId,
  });

  /// `trail:<anchor run id>`; stable for as long as the anchor stays.
  final String key;

  /// "Kastro loop": the anchor's street or place and loop / trail.
  final String name;
  final List<TrailRunFacts> runs;

  /// The run that started the group (its earliest).
  final String? anchorId;

  TrailRunFacts get anchor =>
      runs.firstWhere((r) => r.id == anchorId, orElse: () => runs.first);

  /// The distance every run on this trail is compared over: the anchor's.
  double get refDistanceM => anchor.distanceM;

  /// [r]'s heat-adjusted time over [refDistanceM] (pace, not clock time).
  int normMs(TrailRunFacts r) => r.normalisedMs(refDistanceM);

  /// [normMs], or with [actual] the same time with the heat left in.
  int timeMs(TrailRunFacts r, {bool actual = false}) =>
      actual ? r.actualMs(refDistanceM) : normMs(r);

  /// [best] on the chosen figure.
  TrailRunFacts bestBy({bool actual = false}) => runs.reduce(
    (a, b) => timeMs(b, actual: actual) < timeMs(a, actual: actual) ? b : a,
  );

  /// Switching between True Pace and actual changes some time here.
  bool get hasTwins => runs.any((r) => normMs(r) != r.actualMs(refDistanceM));

  /// The fastest run by heat-adjusted pace (ties go to the earlier run).
  TrailRunFacts get best =>
      runs.reduce((a, b) => normMs(b) < normMs(a) ? b : a);
}

abstract final class Trails {
  /// Groups [runs] into trails. A run with no route, or one that matches no
  /// other, still forms a group of one (the verdict needs it); boards show
  /// only groups with two or more.
  ///
  /// The runner's overrides come first. A split run is a group of its own and
  /// nothing matches through it; a joined run goes into the group holding its
  /// target run, whatever the routes say. Only the overridden run moves: the
  /// runs it used to match keep their group (re-anchored if it was the
  /// anchor). A join whose target is gone (deleted, or a loop of joins) falls
  /// back to the automatic match.
  static List<TrailGroup> group(Iterable<TrailRunFacts> runs) {
    final sorted = [
      for (final r in runs)
        if (r.route != null) r,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final groups = <List<TrailRunFacts>>[];
    // The run each group is matched against and named after: its earliest
    // automatic member (a forced run only anchors a group of its own).
    final anchors = <TrailRunFacts>[];
    final splitIds = <String>{};
    final joins = <TrailRunFacts>[];
    for (final r in sorted) {
      final o = r.override;
      if (o != null && !o.isSplit) {
        joins.add(r);
        continue;
      }
      if (o != null) {
        splitIds.add(r.id);
        groups.add([r]);
        anchors.add(r);
        continue;
      }
      _place(groups, anchors, splitIds, r);
    }
    var pending = joins;
    while (pending.isNotEmpty) {
      final next = <TrailRunFacts>[];
      for (final r in pending) {
        final target = r.override!.joinRunId;
        if (splitIds.contains(target)) {
          // The target left its trail: follow it to where it matches by
          // itself, never into the group of one it now sits in.
          final t = sorted.firstWhere((x) => x.id == target);
          final home = _autoHome(groups, anchors, splitIds, t);
          if (home < 0) {
            _place(groups, anchors, splitIds, r);
          } else {
            _insert(groups[home], r);
          }
          continue;
        }
        final home = groups.indexWhere(
          (g) => g.any((x) => x.id == target && x.id != r.id),
        );
        if (home < 0) {
          next.add(r);
        } else {
          _insert(groups[home], r);
        }
      }
      if (next.length == pending.length) {
        // Nothing moved: a target is gone, or the joins point at each other.
        // Fall back one run at a time, a run whose target is not itself
        // waiting first, so the runs joined to it follow it (B -> A, A gone).
        final waiting = {for (final r in next) r.id};
        final first = next.firstWhere(
          (r) => !waiting.contains(r.override!.joinRunId),
          orElse: () => next.first,
        );
        _place(groups, anchors, splitIds, first);
        next.remove(first);
      }
      pending = next;
    }
    final out =
        [
          for (var i = 0; i < groups.length; i++)
            TrailGroup(
              key: 'trail:${anchors[i].id}',
              name: nameOf(anchors[i]),
              runs: groups[i],
              anchorId: anchors[i].id,
            ),
        ]..sort((a, b) {
          final c = a.runs.first.start.compareTo(b.runs.first.start);
          return c != 0 ? c : a.key.compareTo(b.key);
        });
    return out;
  }

  /// The group [r] would match by its route alone, or -1.
  static int _autoHome(
    List<List<TrailRunFacts>> groups,
    List<TrailRunFacts> anchors,
    Set<String> splitIds,
    TrailRunFacts r,
  ) {
    for (var i = 0; i < groups.length; i++) {
      if (splitIds.contains(anchors[i].id)) continue;
      if (RouteMatch.same(anchors[i].route!, r.route!)) return i;
    }
    return -1;
  }

  /// Puts [r] in the first group whose anchor it matches, else a new one.
  /// Split groups never take a run.
  static void _place(
    List<List<TrailRunFacts>> groups,
    List<TrailRunFacts> anchors,
    Set<String> splitIds,
    TrailRunFacts r,
  ) {
    for (var i = 0; i < groups.length; i++) {
      if (splitIds.contains(anchors[i].id)) continue;
      if (RouteMatch.same(anchors[i].route!, r.route!)) {
        _insert(groups[i], r);
        return;
      }
    }
    groups.add([r]);
    anchors.add(r);
  }

  static void _insert(List<TrailRunFacts> g, TrailRunFacts r) {
    var at = g.length;
    while (at > 0 && g[at - 1].start.isAfter(r.start)) {
      at--;
    }
    g.insert(at, r);
  }

  /// How close [r] sits to the edge of matching its trail [g], or null when
  /// it is the anchor or sits comfortably inside every gate. For the quiet
  /// "looks off" hint, shown on a run the runner may want to move.
  static MatchMargin? marginOf(TrailGroup g, TrailRunFacts r) {
    final a = g.anchor;
    if (a.id == r.id || a.route == null || r.route == null) return null;
    return RouteMatch.margin(a.route!, r.route!);
  }

  /// The trails [run] could be joined to, nearest first: every group but its
  /// own, by how far its start is from the trail's start, within
  /// [maxStartGapM]. Each carries the overlap so the picker can say how close
  /// the ground is.
  /// The picker offers no trail sharing less ground than this with the run.
  static const double minCandidateCover = 0.3;

  static List<TrailCandidate> candidates(
    TrailRunFacts run,
    List<TrailGroup> groups, {
    int limit = 5,
    double maxStartGapM = 5000,
  }) {
    final mine = run.route;
    if (mine == null) return const [];
    final out = <TrailCandidate>[];
    for (final g in groups) {
      if (g.runs.any((r) => r.id == run.id)) continue;
      // A run the runner split out is not a trail to join.
      if (g.runs.length == 1 && g.runs.single.override?.isSplit == true) {
        continue;
      }
      final theirs = g.anchor.route;
      if (theirs == null) continue;
      final gap = RouteMatch.startGapM(mine, theirs);
      if (gap > maxStartGapM) continue;
      // Containment, so a run turned early (wholly on a longer trail) counts.
      final sim = RouteMatch.containment(mine, theirs);
      if (sim < minCandidateCover) continue;
      out.add(TrailCandidate(group: g, startGapM: gap, similarity: sim));
    }
    out.sort((a, b) {
      final c = a.startGapM.compareTo(b.startGapM);
      return c != 0 ? c : b.similarity.compareTo(a.similarity);
    });
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// The group [runId] belongs to, or null.
  static TrailGroup? groupOf(String runId, List<TrailGroup> groups) {
    for (final g in groups) {
      if (g.runs.any((r) => r.id == runId)) return g;
    }
    return null;
  }

  /// "Kastro loop" from where the first run started; editable later. Without
  /// a street or place it is dated, "Trail of 12 Sep".
  static String nameOf(TrailRunFacts anchor) {
    final base = anchor.street ?? anchor.place;
    final loop = anchor.route?.isLoop ?? false;
    if (base == null || base.trim().isEmpty) {
      return 'Trail of ${_dayMonth(anchor.start)}';
    }
    return '${base.trim()} ${loop ? 'loop' : 'trail'}';
  }
}

/// A trail a run could be joined to (the "Same trail as..." picker).
class TrailCandidate {
  const TrailCandidate({
    required this.group,
    required this.startGapM,
    required this.similarity,
  });
  final TrailGroup group;

  /// Metres between the two trails' start points.
  final double startGapM;

  /// Share of the run's ground that lies on the trail (0..1).
  final double similarity;
}

enum TrailBasis { sameTrail, effortPace, baseline, none }

/// How the headline reads; the screen picks the Aurora colour from it.
enum TrailTone { faster, slower, same, baseline, none }

/// A Trail run's result: judged against your earlier runs on the SAME trail
/// when there are any (heat-adjusted pace over the trail's distance: the
/// hills are identical),
/// else on True Pace against your recent trail runs. Never frozen into the sidecar; it is worked out from the index
/// each time it is shown, so it always agrees with the boards.
class TrailResult {
  const TrailResult({
    required this.basis,
    required this.tone,
    required this.headline,
    required this.subline,
    this.lines = const [],
    this.trailName,
    this.isTrailBest = false,
    this.comparedWith,
    this.deltaSec,
    this.distanceDiffM,
    this.differentLength = false,
    this.runsOnTrail = 0,
  });

  final TrailBasis basis;
  final TrailTone tone;

  /// ALL CAPS, like every verdict word.
  final String headline;
  final String subline;

  /// More lines under the subline: climb, best on the trail, the why.
  final List<String> lines;
  final String? trailName;

  /// Fastest run on this trail so far (the cyan PB chip).
  final bool isTrailBest;

  /// "last", "best" or "median": what the headline was measured against.
  final String? comparedWith;

  /// Seconds (heat-adjusted time over the same distance) or s/km (true
  /// pace), positive = faster.
  final double? deltaSec;

  /// Signed metres this run differs from the one it was compared with (null
  /// off a same-trail verdict); positive = longer.
  final double? distanceDiffM;

  /// The two runs differ in length by more than
  /// [TrailVerdict.distanceTolerance], so the gap was worked out on pace.
  final bool differentLength;

  /// How many runs this trail has, this one included (0 off a trail).
  final int runsOnTrail;
}

abstract final class TrailVerdict {
  /// Heat-adjusted time over the trail's distance: inside this, two runs are
  /// level.
  static double timeFloorSec(int refMs) => _max(15, refMs / 1000 * 0.015);

  /// True pace, s/km: inside this, two runs are level. Wider than the road
  /// floor because the grade model is an estimate.
  static double paceFloorSecPerKm(double refSecPerKm) =>
      _max(12, refSecPerKm * 0.025);

  /// Runs whose lengths differ by more than this fraction are not the same
  /// distance. GPS length on one trail wanders about 1-2%, so 3% (150 m on
  /// 5 km) flags a real shortcut or detour, not noise.
  static const double distanceTolerance = 0.03;

  /// Recent trail runs the true-pace median is taken over.
  static const int medianSetSize = 6;

  static double _max(double a, double b) => a > b ? a : b;

  /// The verdict for [current] given every [others] Trail run (any date;
  /// only earlier ones are compared).
  static TrailResult of(
    TrailRunFacts current,
    Iterable<TrailRunFacts> others, {
    Units units = Units.km,
  }) {
    final earlier = [
      for (final r in others)
        if (r.trailMode &&
            r.id != current.id &&
            r.start.isBefore(current.start))
          r,
    ]..sort((a, b) => a.start.compareTo(b.start));

    if (current.route != null) {
      final groups = Trails.group([
        ...others.where((r) => r.id != current.id),
        current,
      ]);
      final g = Trails.groupOf(current.id, groups);
      final onTrail = [
        for (final r in g?.runs ?? const <TrailRunFacts>[])
          if (r.id != current.id && r.start.isBefore(current.start)) r,
      ];
      if (g != null && onTrail.isNotEmpty) {
        return _sameTrail(current, onTrail, g, units);
      }
    }
    return _effort(current, earlier, units);
  }

  static TrailResult _sameTrail(
    TrailRunFacts cur,
    List<TrailRunFacts> prior,
    TrailGroup group,
    Units units,
  ) {
    final last = prior.last;
    final ref = group.refDistanceM;
    int norm(TrailRunFacts r) => r.normalisedMs(ref);
    final best = prior.reduce((a, b) => norm(b) < norm(a) ? b : a);
    final deltaS = (norm(last) - norm(cur)) / 1000;
    final floor = timeFloorSec(norm(last));
    final diffM = cur.distanceM - last.distanceM;
    final sameLength =
        last.distanceM <= 0 ||
        diffM.abs() / last.distanceM <= distanceTolerance;
    final when = _dayMonth(last.start);
    final TrailTone tone;
    final String headline;
    final String subline;
    if (deltaS >= floor) {
      tone = TrailTone.faster;
      headline = 'FASTER ON THIS TRAIL';
      subline =
          '${PaceFormat.mmss(deltaS)} quicker than $when, your last run here.';
    } else if (deltaS <= -floor) {
      tone = TrailTone.slower;
      headline = 'SLOWER ON THIS TRAIL';
      subline =
          '${PaceFormat.mmss(-deltaS)} slower than $when, your last run here.';
    } else {
      tone = TrailTone.same;
      headline = 'NO REAL CHANGE';
      final gap = deltaS.abs().round() == 0
          ? (sameLength ? 'Same time as' : 'Same pace as')
          : '${PaceFormat.mmss(deltaS.abs())} '
                '${deltaS > 0 ? 'quicker than' : 'slower than'}';
      subline =
          '$gap $when, your last run here. Inside the run-to-run noise '
          '(${PaceFormat.mmss(floor)}).';
    }

    final isBest = norm(cur) < norm(best) - floor * 1000;
    final lines = <String>[
      '${group.name}, your ${_ordinal(prior.length + 1)} run here.',
      'Moving time ${_clock(cur.movingMs)}, was ${_clock(last.movingMs)}.',
    ];
    if (!sameLength) {
      lines.add(
        'This run was ${_dist(diffM.abs(), units)} '
        '${diffM < 0 ? 'shorter' : 'longer'} than $when; compared on pace '
        'over ${_dist(ref, units)}.',
      );
    }
    final heat = _heatLine(cur, last);
    if (heat != null) lines.add(heat);
    final climb = _climbLine(cur, last, units);
    if (climb != null) lines.add(climb);
    if (isBest) {
      lines.add('Your best on this trail.');
    } else if (best.id == last.id) {
      lines.add('That $when run is also your best here.');
    } else {
      final off = (norm(cur) - norm(best)) / 1000;
      lines.add(
        'Your best here is ${_clock(norm(best))} '
        '(${_dayMonth(best.start)}${_cool(best) ? '' : ', cool-day time'}). '
        '${off.abs() < floor ? 'You were level with it.' : 'You were ${PaceFormat.mmss(off)} off.'}',
      );
    }
    return TrailResult(
      basis: TrailBasis.sameTrail,
      tone: tone,
      headline: headline,
      subline: subline,
      lines: lines,
      trailName: group.name,
      isTrailBest: isBest,
      comparedWith: 'last',
      deltaSec: deltaS,
      distanceDiffM: diffM,
      differentLength: !sameLength,
      runsOnTrail: prior.length + 1,
    );
  }

  /// Neither run was run in heat worth naming, so no heat line is needed.
  static bool _cool(TrailRunFacts r) => !r.factors.hot;

  /// "In cool conditions that is 1:01:12, was 1:02:40." when either run was
  /// hot, so the heat-adjusted comparison is never a surprise.
  static String? _heatLine(TrailRunFacts cur, TrailRunFacts last) {
    if (_cool(cur) && _cool(last)) return null;
    return 'In cool conditions that is ${_clock(cur.heatAdjustedMovingMs)}, '
        'was ${_clock(last.heatAdjustedMovingMs)}.';
  }

  static TrailResult _effort(
    TrailRunFacts cur,
    List<TrailRunFacts> earlier,
    Units units,
  ) {
    final truePace = cur.truePaceSecPerKm;
    if (truePace == null) {
      return const TrailResult(
        basis: TrailBasis.none,
        tone: TrailTone.none,
        headline: 'NO VERDICT',
        subline: 'No elevation on this run, so no true pace.',
      );
    }
    final withPace = [
      for (final r in earlier)
        if (r.truePaceSecPerKm != null) r,
    ];
    final distKm = cur.distanceM / 1000;
    final climb = cur.climbM == null
        ? ''
        : ' with ${_height(cur.climbM!, units)} of climb';
    final dist = '${distKm.toStringAsFixed(1)} km';
    final now = TruePaceText.headline(cur.rawPaceSecPerKm, cur.factors, units);
    if (withPace.isEmpty) {
      return TrailResult(
        basis: TrailBasis.baseline,
        tone: TrailTone.baseline,
        headline: 'BASELINE SET',
        subline: '$now over $dist$climb. Your next trail run gets a verdict.',
      );
    }
    final set = withPace.length > medianSetSize
        ? withPace.sublist(withPace.length - medianSetSize)
        : withPace;
    final median = _median([for (final r in set) r.truePaceSecPerKm!]);
    final delta = median - truePace;
    final floor = paceFloorSecPerKm(median);
    final vs =
        '(${PaceFormat.paceBare(truePace, units)} vs ${PaceFormat.pace(median, units)})';
    final TrailTone tone;
    final String headline;
    final String subline;
    if (delta >= floor) {
      tone = TrailTone.faster;
      headline = 'FASTER';
      subline =
          'True pace ${PaceFormat.delta(delta, units)} quicker than your '
          'recent trail runs $vs.';
    } else if (delta <= -floor) {
      tone = TrailTone.slower;
      headline = 'SLOWER';
      subline =
          'True pace ${PaceFormat.delta(delta, units)} slower than your '
          'recent trail runs $vs.';
    } else {
      tone = TrailTone.same;
      headline = 'NO REAL CHANGE';
      subline =
          'True pace within ${PaceFormat.delta(delta, units)} of your '
          'recent trail runs $vs. Inside the noise '
          '(${PaceFormat.delta(floor, units)}).';
    }
    return TrailResult(
      basis: TrailBasis.effortPace,
      tone: tone,
      headline: headline,
      subline: subline,
      lines: [
        'First time on this trail, so it is judged on true pace: your pace '
            'with the hills and the heat taken out.',
        '$now over $dist$climb.',
      ],
      comparedWith: 'median',
      deltaSec: delta,
    );
  }

  static double _median(List<double> v) {
    final s = [...v]..sort();
    final n = s.length;
    return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
  }

  /// "Climb 310 m, was 295 m." when both runs have one.
  static String? _climbLine(
    TrailRunFacts cur,
    TrailRunFacts last,
    Units units,
  ) {
    if (cur.climbM == null && last.climbM == null) return null;
    if (cur.climbM == null || last.climbM == null) {
      final one = cur.climbM ?? last.climbM!;
      return cur.climbM != null
          ? 'Climb ${_height(one, units)}.'
          : 'Climb was ${_height(one, units)}.';
    }
    return 'Climb ${_height(cur.climbM!, units)}, '
        'was ${_height(last.climbM!, units)}.';
  }

  /// "0.4 km" / "0.2 mi".
  static String _dist(double m, Units units) => units == Units.mi
      ? '${(m / PaceFormat.metresPerMile).toStringAsFixed(1)} mi'
      : '${(m / 1000).toStringAsFixed(1)} km';

  static String _height(double m, Units units) =>
      units == Units.mi ? '${(m * 3.28084).round()} ft' : '${m.round()} m';

  static String _clock(int ms) {
    final total = (ms / 1000).round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  static String _ordinal(int n) {
    final tens = n % 100;
    if (tens >= 11 && tens <= 13) return '${n}th';
    return switch (n % 10) {
      1 => '${n}st',
      2 => '${n}nd',
      3 => '${n}rd',
      _ => '${n}th',
    };
  }
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _dayMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// What a Trail run adds to the identity lanes (AEROBIC and LONG), never
/// SPEED, which comes from interval sessions only.
///
/// Why: a hilly run is a bigger effort than its pace says, and the lanes
/// otherwise ignore every trail run. The run is scored at its TRUE PACE
/// ([TruePace]: hills per Minetti 2002, heat per the §18.5 table) held over
/// the same distance: the same Daniels-Gilbert VDOT as a road run, fed the
/// flat, cool-day time instead of the clock time. This replaces the old
/// separate "effort pace" credit, and its caps still apply through the one
/// model:
/// - at least [minDistanceM] (a short hilly burst proves little);
/// - it has barometer elevation (GPS-only altitude is too noisy for the
///   grade model, so such a run does not count here, as before);
/// - hills and heat together move the time by at most 20% for scoring
///   ([TruePace.minScoringFactor]; the display clamps are wider), so one wild
///   grade estimate cannot mint a fantasy score. The old "never worse than the clock" rule is gone: True Pace is
///   a fair pace, a long net descent reads slower, and the lanes keep the
///   best reading in a window, so an easy day never lowers a score.
///
/// This is the one place to tune the rule: change it here and Home, the
/// scores and the detail line all follow.
abstract final class TrailScore {
  static const double minDistanceM = 3000;

  /// The moving time a trail run is scored from (the lanes apply True Pace
  /// to it), or null when the run is too short or has no barometer.
  static int? movingMs({
    required double distanceM,
    required int movingMs,
    required ElevSource? elevSrc,
  }) => elevSrc != ElevSource.baro || distanceM < minDistanceM || movingMs <= 0
      ? null
      : movingMs;

  /// The wording on the score detail line.
  static const String note = 'Trail runs count at true pace';

  /// What a LONG reading set by a trail run is called.
  static const String longSource = 'Trail run (true pace)';
}
