/// `files/state/index.json`: a per-run summary cache (Phase 3 plan §3.8,
/// eng-review W5). There is no sqflite index; without this every History
/// load gunzips and analyses every run.
///
/// One entry per run id: mode, template id, comparison key, rep count,
/// start, headline pace, a hash of the shown verdict, the engine version and
/// the mtimes of BOTH the run file and its sidecar (a fix-laps edit, an
/// override or a heat flip only touches the sidecar, and must not leave a
/// stale headline; re-check INFO), plus the run file's size and a hash of
/// the sidecar's bytes, because mtimes can be as coarse as a second. An
/// entry is fresh only when all of them and the engine version still match;
/// anything else rebuilds that one entry.
///
/// Written through [SidecarWriter.replaceText] (serialised, unique tmp,
/// flush, rename), and only when an entry actually changed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;

import 'zone_histogram.dart';

@immutable
class RunIndexEntry {
  const RunIndexEntry({
    required this.id,
    required this.mode,
    this.templateId,
    this.comparisonKey,
    this.repCount,
    required this.start,
    required this.durationMs,
    required this.distanceM,
    this.headlineSecPerKm,
    this.verdictHash,
    required this.engineVersion,
    required this.runMtimeMs,
    required this.runBytes,
    this.sidecarMtimeMs,
    this.sidecarHash,
    this.prior,
    this.weatherStatus,
    this.tempC,
    this.dewPointC,
    this.heatAdj,
    this.derived,
    this.derivedFailed = false,
    this.courseNoFix = false,
    this.row,
  });

  final String id;

  /// Everything a History row, the trend and the verdict ghost read (W5b),
  /// so `list()` never decodes a fresh run. null in an entry written before
  /// W5b: such an entry is stale once and rebuilt.
  final IndexRow? row;

  /// Effective mode (the override when set), wire name.
  final engine.RunMode mode;
  final String? templateId;
  final String? comparisonKey;
  final int? repCount;
  final DateTime start;
  final int durationMs;
  final double distanceM;

  /// Work pace for intervals, whole-run pace otherwise; null without distance.
  final double? headlineSecPerKm;

  /// FNV-1a of the shown verdict's JSON; null when the run has none.
  final String? verdictHash;
  final int engineVersion;
  final int runMtimeMs;
  final int runBytes;

  /// null when the run has no sidecar yet.
  final int? sidecarMtimeMs;
  final String? sidecarHash;

  /// What this run contributes as a prior to later verdicts of its key.
  final engine.PriorRun? prior;

  /// Weather (W1, v1 plan §18.5 index columns); null before any fetch.
  final engine.WeatherStatus? weatherStatus;
  final double? tempC;
  final double? dewPointC;

  /// Slowdown fraction; null when not ok or too hot to compare.
  final double? heatAdj;

  /// Phase 4 per-run data (LB2, plan §3.1): best efforts, from-start splits,
  /// live rep paces, Cooper minute marks, fired nudges. Boards fold over
  /// it. Filled in the background after `list()` (WARN-3), so null until
  /// then, and null when the run could not be analysed.
  final engine.RunDerived? derived;

  /// Building [derived] threw for this entry: it stays off the boards and
  /// is not retried until the entry is rebuilt. Kept in the file so a
  /// systematic bug shows up as a count, not silently as "no boards".
  final bool derivedFailed;

  /// K1: an event run with no course and no GPS fix, so no course can ever
  /// be tagged ("no course, no fix"). Course tagging skips it; the entry is
  /// rebuilt, and this worked out again, when its run file or sidecar
  /// changes.
  final bool courseNoFix;

  RunIndexEntry withDerived(engine.RunDerived? d) => RunIndexEntry.fromJson({
    ...toJson(),
    'derived': d?.toJson(),
    'derived_failed': d == null,
  });

  /// What a board fold needs (LB2 `BoardInput`, LB3 and the LC1 builder).
  engine.BoardInput boardInput() {
    final official = prior?.officialTime ?? false;
    return engine.BoardInput(
      runId: id,
      date: start,
      utcOffsetMin: row?.utcOffsetMin,
      mode: mode,
      comparisonKey: comparisonKey,
      efforts: derived?.bestEfforts.efforts ?? const {},
      // §G time boards (30 min, 1 hour, custom time goals) read these.
      distances: derived?.bestEfforts.distances ?? const {},
      goal: row?.goal,
      goalBoardKey:
          row?.session?.isGoal == true && row!.session!.workSteps.length == 1
          ? engine.GoalCatalogue.boardKeyOf(row!.session!)
          : null,
      headlineSecPerKm: headlineSecPerKm,
      verdictGrade: row?.eligibleAsPrior ?? prior != null,
      officialTimeMs: row?.eventOfficialS != null
          ? row!.eventOfficialS! * 1000
          : official && headlineSecPerKm != null
          ? (headlineSecPerKm! * 5000).round()
          : null,
      // C1: a valid test's raw VO2 estimate and its HV1 twin (the Cooper
      // board, LC1's cooperHistory).
      // A treadmill test stays off the boards and the live compare (7-Nov).
      cooperVo2: row?.cooper?.valid == true && !row!.cooper!.onTreadmill
          ? row!.cooper!.vo2
          : null,
      cooperVo2Adj: row?.cooper?.valid == true && !row!.cooper!.onTreadmill
          ? row!.cooper!.vo2Adjusted
          : null,
      heatFraction: heatAdj,
      gradeFactor: row?.gradeFactor ?? 1,
      headlineGradeFactor: row?.workGradeFactor ?? 1,
      trailDistanceM: trailMovingMs == null ? null : distanceM,
      trailMovingMs: trailMovingMs,
      runDistanceM: distanceM,
      runElapsedMs: row?.eventCleanMs ?? 0,
      eventClockMs: row?.eventClockMs ?? 0,
      eventMovingMs: row?.eventMovingMs ?? 0,
      goalEased: row?.goalEased ?? false,
      eventTagged: row?.eventTagged == true,
      onBelt:
          mode == engine.RunMode.treadmill ||
          row?.treadmillInclinePct != null ||
          row?.cooper?.onTreadmill == true,
    );
  }

  /// The moving time a Trail run is scored from in the AEROBIC and LONG
  /// lanes (engine `TrailScore`, at True Pace); null otherwise.
  int? get trailMovingMs => mode != engine.RunMode.trail || row == null
      ? null
      : engine.TrailScore.movingMs(
          distanceM: distanceM,
          movingMs: row!.movingMs ?? durationMs,
          elevSrc: row!.elevSrc,
        );

  /// The live compare's view of this run (LC1); null until the background
  /// batch has built its derived data.
  engine.LiveCandidate? liveCandidate() => derived == null
      ? null
      : engine.LiveCandidate(boardInput(), derived!, durationMs: durationMs);

  /// Marked stale without touching its files' stamps: rebuilt on the next
  /// `list()`, derived data kept (W5b).
  RunIndexEntry withoutRow() =>
      RunIndexEntry.fromJson({...toJson(), 'row': null});

  /// This entry rebuilt for a reason that is not its own files (max HR, a
  /// setting, a prior of the same key: W5b) keeps [o]'s derived data, which
  /// depends only on the run file, the sidecar and the engine.
  RunIndexEntry keepingDerivedOf(RunIndexEntry? o) =>
      o == null || !sameStampAs(o) || (o.derived == null && !o.derivedFailed)
      ? this
      : RunIndexEntry.fromJson({
          ...toJson(),
          'derived': o.derived?.toJson(),
          if (o.derivedFailed) 'derived_failed': true,
        });

  /// Same run file, sidecar and engine as [o] (built from the same inputs).
  bool sameStampAs(RunIndexEntry o) =>
      engineVersion == o.engineVersion &&
      runMtimeMs == o.runMtimeMs &&
      runBytes == o.runBytes &&
      sidecarMtimeMs == o.sidecarMtimeMs &&
      sidecarHash == o.sidecarHash;

  /// Fresh when the run file, the sidecar and the engine are all unchanged
  /// (and the entry carries the W5b row).
  bool isFresh(FileStamp s) =>
      row?.version == IndexRow.currentVersion &&
      engineVersion == engine.engineVersion &&
      runMtimeMs == s.runMtimeMs &&
      runBytes == s.runBytes &&
      sidecarMtimeMs == s.sidecarMtimeMs &&
      sidecarHash == s.sidecarHash;

  Map<String, Object?> toJson() => {
    'id': id,
    'mode': mode.name,
    'template_id': templateId,
    'comparison_key': comparisonKey,
    'rep_count': repCount,
    'start': start.toUtc().toIso8601String(),
    'duration_ms': durationMs,
    'distance_m': distanceM,
    'headline_s_per_km': headlineSecPerKm,
    'verdict_hash': verdictHash,
    'engine_version': engineVersion,
    'run_mtime_ms': runMtimeMs,
    'run_bytes': runBytes,
    'sidecar_mtime_ms': sidecarMtimeMs,
    'sidecar_hash': sidecarHash,
    'prior': prior?.toJson(),
    'weather_status': weatherStatus?.name,
    'temp_c': tempC,
    'dew_point_c': dewPointC,
    'adj': heatAdj,
    'derived': derived?.toJson(),
    if (derivedFailed) 'derived_failed': true,
    if (courseNoFix) 'course_no_fix': true,
    'row': row?.toJson(),
  };

  factory RunIndexEntry.fromJson(Map<String, Object?> j) => RunIndexEntry(
    id: j['id']! as String,
    mode: engine.RunMode.decode(
      j['mode']! as String,
      schema: engine.RunFile.schema,
    ),
    templateId: j['template_id'] as String?,
    comparisonKey: j['comparison_key'] as String?,
    repCount: j['rep_count'] as int?,
    start: DateTime.parse(j['start']! as String).toUtc(),
    durationMs: j['duration_ms']! as int,
    distanceM: (j['distance_m']! as num).toDouble(),
    headlineSecPerKm: (j['headline_s_per_km'] as num?)?.toDouble(),
    verdictHash: j['verdict_hash'] as String?,
    engineVersion: j['engine_version']! as int,
    runMtimeMs: j['run_mtime_ms']! as int,
    runBytes: j['run_bytes']! as int,
    sidecarMtimeMs: j['sidecar_mtime_ms'] as int?,
    sidecarHash: j['sidecar_hash'] as String?,
    prior: j['prior'] == null
        ? null
        : engine.PriorRun.fromJson(j['prior']! as Map<String, Object?>),
    weatherStatus: engine.WeatherStatus.values
        .where((s) => s.name == j['weather_status'])
        .firstOrNull,
    tempC: (j['temp_c'] as num?)?.toDouble(),
    dewPointC: (j['dew_point_c'] as num?)?.toDouble(),
    heatAdj: (j['adj'] as num?)?.toDouble(),
    derived: j['derived'] == null
        ? null
        : engine.RunDerived.fromJson(j['derived']! as Map<String, Object?>),
    derivedFailed: j['derived_failed'] == true,
    courseNoFix: j['course_no_fix'] == true,
    row: IndexRow.fromJson(j['row'] as Map<String, Object?>?),
  );

  /// Built from a fresh analysis ([a] null when the run could not be
  /// analysed; the entry still lists it).
  factory RunIndexEntry.of({
    required engine.RunFile run,
    required engine.RunSidecar? sidecar,
    required engine.RunAnalysis? a,
    required engine.Verdict? shownVerdict,
    required FileStamp stamp,
  }) {
    final mode = sidecar?.runTypeOverride ?? a?.mode ?? run.mode;
    final durationMs = run.end.difference(run.start).inMilliseconds;
    final weather = engine.WeatherRecord.fromJson(sidecar?.weather);
    final whole = run.distanceM > 0
        ? durationMs / 1000 / (run.distanceM / 1000)
        : null;
    return RunIndexEntry(
      id: run.id,
      mode: mode,
      templateId: a?.session?.templateId,
      comparisonKey: a?.comparisonKey,
      repCount: a?.session?.steps.isEmpty ?? true ? null : a!.session!.repCount,
      start: run.start,
      durationMs: durationMs,
      distanceM: run.distanceM,
      headlineSecPerKm: mode == engine.RunMode.intervals
          ? (a?.intervals?.avgWorkPaceSecPerKm ?? whole)
          : whole,
      verdictHash: shownVerdict == null
          ? null
          : fnv1a(jsonEncode(shownVerdict.toJson())),
      engineVersion: engine.engineVersion,
      runMtimeMs: stamp.runMtimeMs,
      runBytes: stamp.runBytes,
      sidecarMtimeMs: stamp.sidecarMtimeMs,
      sidecarHash: stamp.sidecarHash,
      prior: a?.asPrior(run.start),
      weatherStatus: weather?.status,
      tempC: weather?.tempC,
      dewPointC: weather?.dewPointC,
      heatAdj: weather?.adj,
      courseNoFix:
          a?.session?.templateId == engine.SessionSpec.parkrunId &&
          sidecar?.parkrun?.courseId == null &&
          engine.ParkrunCourses.startOf(run) == null,
      row: IndexRow.of(run, a, shownVerdict, sidecar: sidecar),
    );
  }

  /// The derived data for one run, or null when building it threw (~50 ms
  /// for a 2 h run on the A-series phone). Runs in the background isolate.
  static engine.RunDerived? deriveOrNull(
    engine.RunFile run,
    engine.RunAnalysis a,
  ) {
    try {
      return engine.RunDerived.of(run, a);
    } catch (e) {
      debugPrint('index: no derived data for ${run.id} ($e)');
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is RunIndexEntry &&
      jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// The History-row part of an index entry (W5b): what `RunSummary` needs
/// without the analysis. Figures are the analysis's own, not recomputed.
@immutable
class IndexRow {
  const IndexRow({
    this.version = currentVersion,
    required this.lapCount,
    this.session,
    this.verdict,
    this.detectedReps,
    this.workPaceSecPerKm,
    this.fadeSecPerKm,
    this.recoveryPaceSecPerKm,
    this.repPacesSecPerKm = const [],
    this.repClean = const [],
    this.eligibleAsPrior = false,
    this.eventStartLat,
    this.eventStartLon,
    this.cooper,
    this.goal,
    this.startLat,
    this.startLon,
    this.place,
    this.street,
    this.title,
    this.trailOverride,
    this.utcOffsetMin,
    this.zoneId,
    this.movingMs,
    this.medianLapSec,
    this.climbM,
    this.descentM,
    this.elevSrc,
    this.gapSecPerKm,
    this.truePaceSecPerKm,
    this.gradeFactor,
    this.heatFactor,
    this.workTruePaceSecPerKm,
    this.workGradeFactor,
    this.avgHr,
    this.hrCoverage,
    this.route,
    this.routeName,
    this.routeOffCount,
    this.routeOffMs,
    this.restingHrBpm,
    this.hrHist,
    this.treadmillInclinePct,
    this.eventOfficialS,
    this.eventCleanMs,
    this.eventClockMs,
    this.eventMovingMs,
    this.goalEased = false,
    this.eventTagged = false,
  });

  /// Bump when a field is added, so old rows are rebuilt once.
  /// 2: the event run's start point (K1 course pick at Start).
  /// 3: [cooper] (C1).
  /// 4: [goal] (LB3b).
  /// 5: [startLat], [startLon], [place], [title], [utcOffsetMin] (run identity).
  /// 6: [movingMs], [medianLapSec].
  /// 7: [street].
  /// 8: [zoneId], and [utcOffsetMin] is the offset where the run STARTED.
  /// 9: [climbM], [descentM], [elevSrc], [gapSecPerKm] (elevation).
  /// 10: [route] (same-trail match).
  /// 11: [routeName], [routeOffCount], [routeOffMs] (the followed route).
  /// 12: True Pace: [truePaceSecPerKm], [gradeFactor], [heatFactor],
  /// [workTruePaceSecPerKm], [workGradeFactor].
  /// 13: [restingHrBpm].
  /// 14: [avgHr], [hrCoverage] (the load check's heart-rate intensity).
  /// 15: [hrHist] (moving seconds per bpm: zone charts and strips).
  /// 16: [route] is also kept for Free runs (they join a trail they match).
  /// 17: [trailOverride] (the runner's split / merge of a trail).
  /// 18: [treadmillInclinePct] (a session run on a treadmill) and the Cooper
  /// figures' treadmill tag.
  /// 19: [climbM], [descentM], [gapSecPerKm] worked out again: the climb
  /// tracker now reads elevation averaged over a short stretch, so sensor
  /// jitter no longer books phantom climb.
  /// 20: [eventOfficialS], [eventWholeRun] (event runs on the 5K board).
  /// 21: [eventWholeRun] also needs no no-fix patch inside the run, and
  /// [eventTagged] (a finished run tagged as the event); rebuilds old rows.
  /// 22: [goalEased] (an eased goal run is an easy run: no Age Norms).
  /// 23: [eventClockMs] (an event run with a break in its trace keeps a place
  /// on the 5K board); rebuilds old rows.
  /// 24: the finder changed (derived data 14: dropouts at the ends of a 5K);
  /// rebuilds old rows.
  /// The row also keeps whether the finder has a GPS 5K (through
  /// `EventClock.of`): bump this too when `BestEffortFinder` changes what it
  /// finds, not only `RunDerived.currentVersion`.
  static const int currentVersion = 24;

  final int version;
  final int lapCount;

  /// A session run on a treadmill: the incline in percent (run file
  /// `treadmillInclinePct`); null for an outdoor run and a free treadmill run.
  final double? treadmillInclinePct;

  /// The official time (seconds) the runner entered for an event run.
  final int? eventOfficialS;

  /// An event run with no warm-up that is one clean GPS stretch: its whole
  /// elapsed time may stand in for a 5K the GPS read just short.
  bool get eventWholeRun => eventCleanMs != null;

  /// ... its elapsed time (engine `EventClock.cleanMs`), the figure the run
  /// page has too; null otherwise.
  final int? eventCleanMs;

  /// An event run of about 5 km with a break in its trace: its start-to-finish
  /// time (engine `EventClock.brokenMs`); null otherwise.
  final int? eventClockMs;

  /// ... and its time seen running (`EventClock.movingMs`), which an official
  /// time is checked against.
  final int? eventMovingMs;

  /// The runner chose ease off on this goal run (sidecar `goal_target.eased`):
  /// an easy run, never a fitness reading.
  final bool goalEased;

  /// The runner tagged this finished run as the event (sidecar
  /// `parkrun.event_tagged`), so it ranks on the 5K board though it was not
  /// started as the event.
  final bool eventTagged;

  /// The recorded session (run file `session`).
  final engine.SessionSpec? session;

  /// The verdict the row shows (intervals only).
  final engine.Verdict? verdict;

  /// Intervals: reps the detector found, headline work pace, fade and
  /// recovery pace; every rep's pace (null when it has none) and whether it
  /// was clean.
  final int? detectedReps;
  final double? workPaceSecPerKm;
  final double? fadeSecPerKm;
  final double? recoveryPaceSecPerKm;
  final List<double?> repPacesSecPerKm;
  final List<bool> repClean;

  /// Counts towards later verdicts and the trend's rolling median.
  final bool eligibleAsPrior;

  /// K1: an event run's first fix (5 dp, about 1 m), so Start can pick the
  /// course the runner is standing at without decoding a run file. Null
  /// for other runs and without a fix. Stays on the phone like the file.
  final double? eventStartLat;
  final double? eventStartLon;

  /// A 12-minute test's result (C1); null for every other run.
  final CooperFigures? cooper;

  /// A GOAL run's locked-in result (§G); null for every other run. Custom
  /// goal boards rank it.
  final engine.GoalResult? goal;

  /// Where any run started (first fix, 4 dp, about 11 m): lets a new run
  /// reuse a nearby earlier run's [place] and lets History show a place
  /// without decoding a file. Null without a fix. Stays on the phone.
  final double? startLat;
  final double? startLon;

  /// The place name the phone's geocoder gave the start point (sidecar
  /// `place`); null until resolved, and without a fix or geocoder.
  final String? place;

  /// The start's street name (no house number); null until looked up.
  final String? street;

  /// The runner's own name for the run (sidecar `title`); null = automatic.
  final String? title;

  /// The runner's own call on this run's trail (sidecar `trail_override`):
  /// split out of its trail, or joined to another run's. Null = automatic.
  final engine.TrailOverride? trailOverride;

  /// UTC offset in minutes where the run started, at its start instant
  /// (zone from the start fix, else the file's zone, else the sidecar's
  /// stamp); null only when none is known, and then the phone's current
  /// zone is used.
  final int? utcOffsetMin;

  /// The IANA zone the run started in; null without a fix or a file zone.
  final String? zoneId;

  /// The run's duration without paused time, ms (warm-up stays in). Null
  /// only in a row built by a test; every rebuilt row has it.
  final int? movingMs;

  /// Laps run: the median moving time of its complete laps, seconds, a
  /// partial final lap left out. Null for every other run type and for a
  /// Laps run with no measurable lap.
  final double? medianLapSec;

  /// Total climb and descent in metres (barometer + GPS fused on the phone,
  /// dead band applied, pauses left out); null for a run with no elevation
  /// (indoor, an import, a run before schema 5).
  final double? climbM;
  final double? descentM;

  /// Where the elevation came from, so a later comparison can weigh a GPS-only
  /// figure less than a barometer one.
  final engine.ElevSource? elevSrc;

  /// The whole run's hills-only pace in s/km (Minetti energy-cost model, an
  /// estimate); superseded by [truePaceSecPerKm], kept so rows stay
  /// readable. Null without
  /// elevation or under 500 m.
  final double? gapSecPerKm;

  /// TRUE PACE of the whole run, s/km: the moving pace with the hills and the
  /// heat taken out (engine `TruePace`), i.e. flat ground on a cool day. The
  /// pace every comparison, score, board and trend uses. Null for a run under
  /// 500 m.
  final double? truePaceSecPerKm;

  /// The whole run's hills and heat multipliers behind [truePaceSecPerKm],
  /// for the breakdown line (1 = no effect). [gradeFactor] is 1 without
  /// barometer elevation (see [elevSrc]).
  final double? gradeFactor;
  final double? heatFactor;

  /// Intervals: the session's work pace as True Pace, and the hills factor
  /// over its work reps (the heat factor is [heatFactor]); null for every
  /// other run.
  final double? workTruePaceSecPerKm;
  final double? workGradeFactor;

  /// Average heart rate over moving time that had a reading, and the share of
  /// moving time that had one; null with no strap. The "don't overdo it"
  /// check weighs a run by these when the strap covered most of it.
  final double? avgHr;
  final double? hrCoverage;

  /// The whole run's True Pace factors (neutral when none are stored).
  engine.TruePaceFactors get truePaceFactors =>
      engine.TruePaceFactors(grade: gradeFactor ?? 1, heat: heatFactor ?? 1);

  /// The simplified GPS track of a Trail run, so two runs can be matched as
  /// the same trail without opening a file. Null for every other run type,
  /// for a run with no fixes or under 500 m.
  final engine.RouteSignature? route;

  /// The route the run followed (run file `route`), how many times it left
  /// it and for how long: History's route badge reads these.
  final String? routeName;
  final int? routeOffCount;
  final int? routeOffMs;

  /// The lowest 2-minute HR in the first minutes of the run ([engine.RestingHr]),
  /// the readiness line's resting-HR proxy; null without a strap or a rest-ish
  /// start.
  final int? restingHrBpm;

  /// Moving seconds per bpm; the zone split is worked out from it at view
  /// time, so the runner's zone method can change without a re-index. Null
  /// without a strap.
  final HrHist? hrHist;

  factory IndexRow.of(
    engine.RunFile run,
    engine.RunAnalysis? a,
    engine.Verdict? shownVerdict, {
    engine.RunSidecar? sidecar,
  }) {
    final first = engine.RunIdentity.startOf(run);
    final started = run.session?.templateId == engine.SessionSpec.parkrunId;
    final tagged = sidecar?.parkrun?.eventTagged == true;
    final isEvent = started || tagged;
    final clock = !isEvent || a == null
        ? engine.EventClock.none
        : engine.EventClock.of(
            run,
            indoor: a.indoor,
            noisy: a.noisy,
            has5k: const engine.BestEffortFinder()
                .find(run, a)
                .efforts
                .containsKey(engine.BestEffortDistance.k5),
            warmUp: started && run.session?.warmupSeconds != 0,
          );
    double dp4(double v) => (v * 1e4).round() / 1e4;
    final m = a?.intervals;
    final start = run.session?.templateId == engine.SessionSpec.parkrunId
        ? engine.ParkrunCourses.startOf(run)
        : null;
    double dp5(double v) => (v * 1e5).round() / 1e5;
    final zone = engine.RunZone.resolve(
      run,
      zoneId: sidecar?.zoneId,
      stampedOffsetMin: sidecar?.utcOffsetMin,
    );
    final elev = engine.RunElevation.of(run);
    final hr = hrSummaryOf(run);
    double dp1(double v) => (v * 10).round() / 10;
    return IndexRow(
      lapCount: run.laps.length,
      session: run.session,
      verdict: shownVerdict,
      detectedReps: m?.reps.length,
      workPaceSecPerKm: m?.avgWorkPaceSecPerKm,
      fadeSecPerKm: m?.fadeSecPerKm,
      recoveryPaceSecPerKm: m?.recoveryPaceSecPerKm,
      repPacesSecPerKm: [
        for (final r in m?.reps ?? const <engine.RepMetrics>[]) r.paceSecPerKm,
      ],
      repClean: [
        for (final r in m?.reps ?? const <engine.RepMetrics>[]) r.clean,
      ],
      eligibleAsPrior: a?.eligibleAsPrior ?? false,
      eventStartLat: start == null ? null : dp5(start.lat),
      eventStartLon: start == null ? null : dp5(start.lon),
      cooper: CooperFigures.of(a?.cooper),
      goal: a?.goal,
      startLat: first == null ? null : dp4(first.lat),
      startLon: first == null ? null : dp4(first.lon),
      place: sidecar?.place,
      street: sidecar?.street,
      title: sidecar?.title,
      trailOverride: sidecar?.trailOverride,
      utcOffsetMin: zone?.offsetMin,
      zoneId: zone?.zoneId,
      movingMs: engine.RunTimes.movingMs(run),
      medianLapSec:
          (sidecar?.runTypeOverride ?? a?.mode ?? run.mode) ==
              engine.RunMode.laps
          ? engine.RunTimes.medianLapSec(run)
          : null,
      climbM: elev == null ? null : dp1(elev.ascentM),
      descentM: elev == null ? null : dp1(elev.descentM),
      elevSrc: elev?.src,
      gapSecPerKm: elev?.gapSecPerKm == null ? null : dp1(elev!.gapSecPerKm!),
      truePaceSecPerKm: a?.truePace == null
          ? null
          : dp1(a!.truePace!.trueSecPerKm),
      gradeFactor: a?.truePace == null ? null : dp4(a!.truePace!.factors.grade),
      heatFactor: a?.truePace == null ? null : dp4(a!.truePace!.factors.heat),
      workTruePaceSecPerKm: a?.trueWorkPaceSecPerKm == null
          ? null
          : dp1(a!.trueWorkPaceSecPerKm!),
      workGradeFactor: a?.trueWorkPaceSecPerKm == null
          ? null
          : dp4(a!.workFactors.grade),
      avgHr: hr == null ? null : dp1(hr.avgHr),
      hrCoverage: hr == null ? null : dp4(hr.coverage),
      // Trail runs, and Free runs (which join a trail they match).
      route:
          const {
            engine.RunMode.trail,
            engine.RunMode.free,
          }.contains(sidecar?.runTypeOverride ?? a?.mode ?? run.mode)
          ? engine.RouteSignature.of(run)
          : null,
      routeName: run.route?.name,
      routeOffCount: run.route?.offRouteCount,
      routeOffMs: run.route?.offRouteMs,
      restingHrBpm: engine.RestingHr.of(run),
      hrHist: HrHist.of(run),
      treadmillInclinePct: run.treadmillInclinePct,
      eventOfficialS: isEvent ? sidecar?.parkrun?.officialTimeSeconds : null,
      goalEased: sidecar?.goalTarget?.eased ?? false,
      eventTagged: tagged,
      eventCleanMs: clock.cleanMs > 0 ? clock.cleanMs : null,
      eventClockMs: clock.brokenMs > 0 ? clock.brokenMs : null,
      eventMovingMs: clock.movingMs > 0 ? clock.movingMs : null,
    );
  }

  Map<String, Object?> toJson() => {
    'v': version,
    'laps': lapCount,
    'session': session?.toJson(),
    'verdict': verdict?.toJson(),
    'reps': detectedReps,
    'work_s_per_km': workPaceSecPerKm,
    'fade_s_per_km': fadeSecPerKm,
    'recovery_s_per_km': recoveryPaceSecPerKm,
    'rep_paces_s_per_km': repPacesSecPerKm,
    'rep_clean': repClean,
    'eligible': eligibleAsPrior,
    'start_lat': ?eventStartLat,
    'start_lon': ?eventStartLon,
    'cooper': cooper?.toJson(),
    'goal': goal?.toJson(),
    'lat': ?startLat,
    'lon': ?startLon,
    'place': ?place,
    'street': ?street,
    'title': ?title,
    'trail_ov': ?trailOverride?.toJson(),
    'utc_offset_min': ?utcOffsetMin,
    'zone_id': ?zoneId,
    'moving_ms': ?movingMs,
    'median_lap_s': ?medianLapSec,
    'climb_m': ?climbM,
    'descent_m': ?descentM,
    'elev_src': ?elevSrc?.name,
    'gap_s_per_km': ?gapSecPerKm,
    'true_s_per_km': ?truePaceSecPerKm,
    'grade_x': ?gradeFactor,
    'heat_x': ?heatFactor,
    'work_true_s_per_km': ?workTruePaceSecPerKm,
    'work_grade_x': ?workGradeFactor,
    'avg_hr': ?avgHr,
    'hr_cov': ?hrCoverage,
    'route': ?route?.toJson(),
    'route_name': ?routeName,
    'route_off_n': ?routeOffCount,
    'route_off_ms': ?routeOffMs,
    'rest_hr': ?restingHrBpm,
    'hr_hist': ?hrHist?.toJson(),
    'tm_incline': ?treadmillInclinePct,
    'ev_off': ?eventOfficialS,
    'ev_clean': ?eventCleanMs,
    'ev_clock': ?eventClockMs,
    'ev_mov': ?eventMovingMs,
    if (goalEased) 'goal_eased': true,
    if (eventTagged) 'ev_tag': true,
  };

  /// null for a missing or unreadable row (the entry is then stale).
  static IndexRow? fromJson(Map<String, Object?>? j) {
    if (j == null) return null;
    try {
      double? d(String k) => (j[k] as num?)?.toDouble();
      return IndexRow(
        version: j['v']! as int,
        lapCount: j['laps']! as int,
        session: j['session'] == null
            ? null
            : engine.SessionSpec.fromJson(
                j['session']! as Map<String, Object?>,
              ),
        verdict: j['verdict'] == null
            ? null
            : engine.Verdict.fromJson(j['verdict']! as Map<String, Object?>),
        detectedReps: j['reps'] as int?,
        workPaceSecPerKm: d('work_s_per_km'),
        fadeSecPerKm: d('fade_s_per_km'),
        recoveryPaceSecPerKm: d('recovery_s_per_km'),
        repPacesSecPerKm: [
          for (final v in (j['rep_paces_s_per_km'] as List?) ?? const [])
            (v as num?)?.toDouble(),
        ],
        repClean: [
          for (final v in (j['rep_clean'] as List?) ?? const []) v == true,
        ],
        eligibleAsPrior: j['eligible'] == true,
        eventStartLat: d('start_lat'),
        eventStartLon: d('start_lon'),
        cooper: CooperFigures.fromJson(j['cooper'] as Map<String, Object?>?),
        goal: j['goal'] == null
            ? null
            : engine.GoalResult.fromJson(j['goal']! as Map<String, Object?>),
        startLat: d('lat'),
        startLon: d('lon'),
        place: j['place'] as String?,
        street: j['street'] as String?,
        title: j['title'] as String?,
        trailOverride: engine.TrailOverride.fromJson(j['trail_ov']),
        utcOffsetMin: j['utc_offset_min'] as int?,
        zoneId: j['zone_id'] as String?,
        movingMs: j['moving_ms'] as int?,
        medianLapSec: d('median_lap_s'),
        climbM: d('climb_m'),
        descentM: d('descent_m'),
        elevSrc: engine.ElevSource.values
            .where((e) => e.name == j['elev_src'])
            .firstOrNull,
        gapSecPerKm: d('gap_s_per_km'),
        truePaceSecPerKm: d('true_s_per_km'),
        gradeFactor: d('grade_x'),
        heatFactor: d('heat_x'),
        workTruePaceSecPerKm: d('work_true_s_per_km'),
        workGradeFactor: d('work_grade_x'),
        avgHr: d('avg_hr'),
        hrCoverage: d('hr_cov'),
        route: engine.RouteSignature.fromJson(j['route']),
        routeName: j['route_name'] as String?,
        routeOffCount: j['route_off_n'] as int?,
        routeOffMs: j['route_off_ms'] as int?,
        restingHrBpm: j['rest_hr'] as int?,
        hrHist: HrHist.fromJson(j['hr_hist']),
        treadmillInclinePct: d('tm_incline'),
        eventOfficialS: j['ev_off'] as int?,
        eventCleanMs: j['ev_clean'] as int?,
        eventClockMs: j['ev_clock'] as int?,
        eventMovingMs: j['ev_mov'] as int?,
        goalEased: j['goal_eased'] == true,
        eventTagged: j['ev_tag'] == true,
      );
    } catch (e) {
      debugPrint('index: unreadable row ($e)');
      return null;
    }
  }
}

/// A 12-minute test's figures as History, Trend, the boards and LC1 read
/// them (C1): the analysis's own `CooperResult`, not recomputed.
@immutable
class CooperFigures {
  const CooperFigures({
    required this.valid,
    required this.testDistanceM,
    this.vo2,
    this.vo2Adjusted,
    this.minuteM = const [],
    this.treadmillInclinePct,
  });

  static CooperFigures? of(engine.CooperResult? c) => c == null
      ? null
      : CooperFigures(
          valid: c.valid,
          testDistanceM: c.testDistanceM,
          vo2: c.estimate?.vo2,
          vo2Adjusted: c.vo2Adjusted,
          minuteM: c.minuteM ?? const [],
          treadmillInclinePct: c.treadmillInclinePct,
        );

  /// The test was run on a treadmill at this incline (percent). Such a test
  /// is kept out of the boards, the live compare and the coach's VO2 reading;
  /// the VO2 trend shows it as a hollow bar.
  final double? treadmillInclinePct;

  bool get onTreadmill => treadmillInclinePct != null;

  /// Gives a VO2 estimate (not paused, short, indoor or noisy).
  final bool valid;
  final double testDistanceM;

  /// Raw estimate; null when invalid.
  final double? vo2;

  /// HV1 twin; null without weather or when the heat changed nothing.
  final double? vo2Adjusted;

  /// The prime figure (product call 27-Sep): the HV1 twin when the heat
  /// adjusted anything, the raw estimate otherwise. Computed, never
  /// stored, so old index rows need no migration.
  double? get primeVo2 => vo2Adjusted ?? vo2;

  /// Cumulative metres at minutes 1..12; empty when invalid.
  final List<double> minuteM;

  Map<String, Object?> toJson() => {
    'valid': valid,
    'd': testDistanceM,
    'vo2': vo2,
    'vo2_adj': vo2Adjusted,
    'minute_m': minuteM,
    'tm_incline': ?treadmillInclinePct,
  };

  static CooperFigures? fromJson(Map<String, Object?>? j) {
    if (j == null) return null;
    double? d(String k) => (j[k] as num?)?.toDouble();
    return CooperFigures(
      valid: j['valid'] == true,
      testDistanceM: d('d') ?? 0,
      vo2: d('vo2'),
      vo2Adjusted: d('vo2_adj'),
      minuteM: [
        for (final v in (j['minute_m'] as List?) ?? const [])
          (v as num).toDouble(),
      ],
      treadmillInclinePct: d('tm_incline'),
    );
  }
}

/// What the cache checks on disk for one run.
@immutable
class FileStamp {
  const FileStamp({
    required this.runMtimeMs,
    required this.runBytes,
    this.sidecarMtimeMs,
    this.sidecarHash,
  });

  final int runMtimeMs;
  final int runBytes;
  final int? sidecarMtimeMs;
  final String? sidecarHash;

  /// null when the run file is gone.
  static Future<FileStamp?> of(File run, File sidecar) async {
    final rs = await run.stat();
    if (rs.type == FileSystemEntityType.notFound) return null;
    final ss = await sidecar.stat();
    final hasSidecar = ss.type != FileSystemEntityType.notFound;
    return FileStamp(
      runMtimeMs: rs.modified.millisecondsSinceEpoch,
      runBytes: rs.size,
      sidecarMtimeMs: hasSidecar ? ss.modified.millisecondsSinceEpoch : null,
      sidecarHash: hasSidecar ? fnv1a(await sidecar.readAsString()) : null,
    );
  }
}

/// The whole cache. Unknown or damaged content reads as empty (it is a
/// cache: the next `list()` rebuilds it from the files).
@immutable
class RunIndex {
  const RunIndex(this.entries, {this.inputs});

  /// Phase 4 `derived` is an optional field filled in the background, so it
  /// needs no bump (a bump would force a full synchronous rebuild on the
  /// first open).
  static const int schema = 1;
  static const RunIndex empty = RunIndex({});

  final Map<String, RunIndexEntry> entries;

  /// Fingerprint of everything outside the files that changes an analysis
  /// (max-HR inputs, event names, the heat-compare setting: W5b, W2).
  /// When it differs, every entry is rebuilt (derived data kept).
  final String? inputs;

  String encode() => jsonEncode({
    'schema': schema,
    'inputs': ?inputs,
    'runs': [
      for (final id in (entries.keys.toList()..sort())) entries[id]!.toJson(),
    ],
  });

  static RunIndex decode(String? text) {
    if (text == null) return empty;
    try {
      final j = jsonDecode(text) as Map<String, Object?>;
      if (j['schema'] != schema) return empty;
      return RunIndex({
        for (final e in j['runs']! as List<Object?>)
          (e! as Map<String, Object?>)['id']! as String: RunIndexEntry.fromJson(
            e as Map<String, Object?>,
          ),
      }, inputs: j['inputs'] as String?);
    } catch (e) {
      debugPrint('index: unreadable, rebuilding ($e)');
      return empty;
    }
  }

  static Future<RunIndex> read(File f) async =>
      decode(await f.exists() ? await f.readAsString() : null);
}

/// FNV-1a 32-bit, hex: stable across runs and platforms (String.hashCode is
/// not guaranteed to be).
String fnv1a(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h ^= b;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}
