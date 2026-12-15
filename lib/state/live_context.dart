/// The live "you vs you" context for a Start (Phase 4 plan §3.2, LC1).
///
/// Built from `index.json` (W5b) and each entry's derived data (LB2), never
/// from run files. The expensive part (reading and decoding the index into
/// candidates) is [LiveContextSource.prepare]d ahead, off the UI isolate:
/// when the Start screen opens and whenever the index has changed. Start
/// itself only plans over the candidates it has (the last prepare's, even
/// if the index moved since), inside a 150 ms budget (WARN-3); never
/// prepared, a timeout, an empty plan or any error: the answer is null: Start goes ahead with no compare,
/// no overlay and nothing said (#59 review P2).
///
/// On by default ([kLiveCompare]) since the Voice detail setting shipped
/// (Settings → Voice: Coach, Everything, Minimal). That was the in-app mute
/// this waited for (LV2, #48 review): Laps and Intervals runs have no room for
/// a "Mute tips" notification action, and Minimal now silences every compare
/// line (the overlay still shows it) alongside the Coaching tips switch.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/perf_diagnostics.dart';
import '../platform/gateway.dart';
import '../platform/session_codec.dart';
import 'history_store.dart' show runModeOf;
import 'run_index.dart';
import 'trail_ghost.dart';

/// `--dart-define=LIVE_COMPARE=false` turns the live compare off. It is also
/// what carries the known trails for the in-run ghost.
const bool kLiveCompare = bool.fromEnvironment(
  'LIVE_COMPARE',
  defaultValue: true,
);

class LiveContextSource {
  LiveContextSource({
    required this.indexFile,
    this.budget = const Duration(milliseconds: 150),
    this.names = kEventNames,
    DateTime Function()? now,
    this.utcOffsetMin,
    this.trailGhosts,
    this.effortHr,
  }) : now = now ?? DateTime.now;

  /// The known trails handed to the recorder for a Free or Trail run (the
  /// in-run ghost); null = none (tests, and apps with no run directory).
  final TrailGhostSource? trailGhosts;

  /// Test seam: a source already prepared over [candidates] (no index).
  @visibleForTesting
  LiveContextSource.prepared(
    List<engine.LiveCandidate> candidates, {
    this.names = kEventNames,
    DateTime Function()? now,
    this.utcOffsetMin,
    this.trailGhosts,
    engine.EffortHr Function()? effortHr,
  }) : indexFile = File('/nonexistent/index.json'),
       effortHr = effortHr ?? _testEffortHr,
       budget = const Duration(milliseconds: 150),
       now = now ?? DateTime.now {
    _cached = candidates;
    _cachedVersion = _preparedForTest;
  }

  static const String _preparedForTest = 'prepared';
  static engine.EffortHr _testEffortHr() => const engine.EffortHr(190);

  /// Test seam for the phone's UTC offset.
  final int? utcOffsetMin;

  final File indexFile;
  final Duration budget;
  final engine.EventNames names;
  final DateTime Function() now;

  /// [now] as the runner's wall clock, the clock run dates are on
  /// (`RunIdentity.localStart`): what every engine call here takes. Native
  /// timestamps (`builtAtMs`) stay on [now].
  DateTime _wall([DateTime? at]) {
    final t = at ?? now();
    return engine.RunIdentity.localStart(
      t.toUtc(),
      utcOffsetMin ?? t.timeZoneOffset.inMinutes,
    );
  }

  /// The runner's HR yardsticks for the VO2 effort gate (read live, so a
  /// settings change applies at once). Null, or a default max HR the runner
  /// never set, means no HR judgement: every run is judged as one without HR.
  final engine.EffortHr Function()? effortHr;
  engine.EffortHr get _hr => effortHr?.call() ?? engine.EffortHr.none;

  String? _cachedVersion;

  /// The runs the last prepare read (the Counted runs list shows them).
  List<engine.LiveCandidate> get preparedCandidates => _cached;

  /// Which index the last prepare read; changes when a run lands.
  String? get indexVersion => _cachedVersion;
  List<engine.LiveCandidate> _cached = const [];
  Future<void>? _preparing;

  /// Reads the index into candidates in a background isolate when it has
  /// changed since the last prepare. Call when Start opens; cheap when
  /// nothing changed (one stat). Never throws.
  Future<void> prepare() {
    // The known trails read two run files each: never awaited by callers,
    // and ready by the time the runner has picked a mode.
    unawaited(trailGhosts?.prepare() ?? Future<void>.value());
    return _cachedVersion == _preparedForTest
        ? Future<void>.value()
        : _preparing ??= _prepare().whenComplete(() => _preparing = null);
  }

  Future<void> _prepare() async {
    try {
      final version = await _versionOf(indexFile);
      if (version == null || version == _cachedVersion) return;
      final path = indexFile.path;
      final sw = Stopwatch()..start();
      final (candidates, runs) = await Isolate.run(() => _candidatesAt(path));
      if (kPerfDiagnostics) {
        PerfDiagnostics.instance.recordPrepare(sw.elapsed, runs);
      }
      _cached = candidates;
      _cachedVersion = version;
    } catch (e) {
      debugPrint('live: prepare failed ($e)');
    }
  }

  static Future<String?> _versionOf(File f) async {
    final stat = await f.stat();
    if (stat.type == FileSystemEntityType.notFound) return null;
    return '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
  }

  /// Runs in the background isolate: the candidates and how many runs the
  /// index holds.
  static (List<engine.LiveCandidate>, int) _candidatesAt(String path) {
    final f = File(path);
    final index = RunIndex.decode(f.existsSync() ? f.readAsStringSync() : null);
    return (
      [for (final e in index.entries.values) ?e.liveCandidate()],
      index.entries.length,
    );
  }

  /// Test seam: runs inside the budget before the fold (a slow index).
  @visibleForTesting
  Future<void> Function()? beforeFold;

  /// The context for a Start of [mode] with [spec] (and [courseKey] for the
  /// Saturday 5 km when the app knows it), or null. Never throws, never
  /// waits longer than [budget]. [preferAlternative]: the runner tapped
  /// the Start target over to its other choice (A10.10, "your PB" vs
  /// predicted), so that one is raced; ignored when there is none.
  /// [coachingMuted]: Settings has Coaching tips (or voice cues) off, so
  /// compares only feed the card.
  Future<LiveContext?> build({
    required RecordMode mode,
    SessionSpec? spec,
    String? courseKey,
    bool preferAlternative = false,
    bool coachingMuted = false,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final ctx = await _build(
        mode,
        spec,
        courseKey,
        preferAlternative,
        coachingMuted,
      ).timeout(budget);
      if (kPerfDiagnostics) PerfDiagnostics.instance.recordBuild(sw.elapsed);
      return withTrails(ctx, mode);
    } on TimeoutException {
      debugPrint('live: context over ${budget.inMilliseconds} ms, none');
      if (kPerfDiagnostics) {
        PerfDiagnostics.instance.recordBuild(
          sw.elapsed,
          outcome: BuildOutcome.timedOut,
        );
      }
      // The trails were prepared ahead and cost no I/O: a slow compare keeps the ghost.
      return withTrails(null, mode);
    } catch (e) {
      debugPrint('live: no context ($e)');
      if (kPerfDiagnostics) {
        PerfDiagnostics.instance.recordBuild(
          sw.elapsed,
          outcome: BuildOutcome.failed,
        );
      }
      return withTrails(null, mode);
    }
  }

  /// [ctx] with the known trails added for a Free or Trail run (the in-run
  /// ghost). With no compare to make ([ctx] null) and a trail to know, a
  /// context of the trails alone: no boards, no target, nothing said by the
  /// compare. Cheap (no I/O): the trails were prepared ahead.
  LiveContext? withTrails(LiveContext? ctx, RecordMode mode) {
    if (mode != RecordMode.free && mode != RecordMode.trail) return ctx;
    final known = trailGhosts?.trails ?? const <engine.GhostTrail>[];
    if (known.isEmpty) return ctx;
    final trails = [for (final t in known) TrailGhostSource.toPigeon(t)];
    if (ctx != null) return ctx..trails = trails;
    return LiveContext(
      boards: const [],
      coachingMuted: true,
      builtAtMs: now().millisecondsSinceEpoch,
      engineVersion: engine.engineVersion,
      trails: trails,
    );
  }

  /// [ctx] carrying the runner's Start choice ([choice], null = not asked: [ctx]
  /// as it was) and, for "chase", the month's furthest run so far (the base of
  /// "furthest run this month"; null when there is none, and then that line
  /// never fires). With no compare to make ([ctx] null) a context of the
  /// choice alone: no boards, and muted only when Settings has coaching tips
  /// off ([coachingMuted]), so "2 k to go" still comes on a first goal run.
  /// Cheap (no I/O): the candidates were prepared ahead.
  LiveContext? withCoachChoice(
    LiveContext? ctx,
    engine.CoachChoice? choice, {
    bool coachingMuted = false,
  }) {
    if (choice == null) return ctx;
    final furthest = choice == engine.CoachChoice.chase
        ? engine.MonthFurthest.of([
            for (final c in _cached) c.input,
          ], now: _wall())
        : null;
    final out =
        ctx ??
        LiveContext(
          boards: const [],
          coachingMuted: coachingMuted,
          builtAtMs: now().millisecondsSinceEpoch,
          engineVersion: engine.engineVersion,
        );
    return out
      ..coachChoice = choice.key
      ..monthFurthestM = furthest;
  }

  /// The context for a Start when the live compare is off: the known trails
  /// alone, or null when there are none.
  LiveContext? trailsOnly(RecordMode mode) => withTrails(null, mode);

  Future<LiveContext?> _build(
    RecordMode mode,
    SessionSpec? spec,
    String? courseKey,
    bool preferAlternative,
    bool coachingMuted,
  ) async {
    final version = _cachedVersion == _preparedForTest
        ? _preparedForTest
        : await _versionOf(indexFile);
    if (version == null) return null;
    if (version != _cachedVersion) {
      // Never decode on the UI isolate at Start. The index moved since the
      // last prepare (a derived batch landing after Start opened): race the
      // candidates we have, refresh for next time; never prepared: none.
      unawaited(prepare());
      if (_cachedVersion == null) return null;
    }
    await beforeFold?.call();
    final session = spec?.toEngine();
    final plan = engine.LivePlanner.plan(
      mode: runModeOf(mode),
      session: session,
      courseKey: courseKey,
      runs: _cached,
      names: names,
    );
    // PD2: the event or a goal races its target even before any board has
    // two entries.
    final shown = engine.StartTarget.forSession(
      session,
      runs: _cached,
      now: _wall(),
      names: names,
      hr: _hr,
      courseKey: courseKey,
    );
    final target = preferAlternative ? shown?.alternative ?? shown : shown;
    if (plan.isEmpty && target?.liveTargetMs == null) return null;
    return toPigeon(
      plan,
      builtAt: now(),
      target: target,
      coachingMuted: coachingMuted,
    );
  }

  /// The Home ESTIMATED TIMES card (A10.4) from the last prepare, or null
  /// when never prepared. Cheap (no I/O): call [prepare] first.
  /// The Home fitness hero (product call 27-Sep), from the last prepare,
  /// or null when never prepared. Cheap (no I/O): call [prepare] first.
  engine.FitnessHero? fitnessHero() => _cachedVersion == null
      ? null
      : engine.FitnessHero.of(_cached, now: _wall(), names: names, hr: _hr);

  /// The VO2 figure to carry ([engine.FitnessHero.latest]). Null only when
  /// none has ever qualified, or never prepared.
  engine.FitnessHero? vo2Hero() => _cachedVersion == null
      ? null
      : engine.FitnessHero.latest(_cached, now: _wall(), names: names, hr: _hr);

  /// The line under the VO2 number ([engine.Vo2Trend.line]), or null. Kept
  /// until the index, the max HR or the day changes: the reading resamples
  /// the runs a few thousand times.
  String? vo2TrendLine() {
    if (_cachedVersion == null) return null;
    final hr = _hr, at = _wall();
    final key = (_cachedVersion, hr, DateTime(at.year, at.month, at.day));
    if (_trendKey != key || !identical(_trendFor, _cached)) {
      trendComputes++;
      _trend = engine.Vo2Trend.line(
        engine.Vo2Trend.latest(_cached, now: at, hr: hr),
      );
      _trendKey = key;
      _trendFor = _cached;
    }
    return _trend;
  }

  /// How many times the trend was worked out (cache test).
  @visibleForTesting
  int trendComputes = 0;

  /// Test seam: what [prepare] does on a new index version.
  @visibleForTesting
  void debugNewIndex(List<engine.LiveCandidate> candidates, String version) {
    _cached = candidates;
    _cachedVersion = version;
  }

  String? _trend;
  Object? _trendKey;
  List<engine.LiveCandidate>? _trendFor;

  /// Four identity lanes from the same prepared index as the VO2 hero.
  Map<engine.IdentityLane, engine.IdentityScore> identityScores() =>
      _cachedVersion == null
      ? const {}
      : engine.IdentityScores.of(
          _cached,
          now: _wall(),
          hero: fitnessHero(),
          hr: _hr,
        );

  /// Why the latest 5 km+ run did not count for MID ("Your 5K on 20 Oct
  /// didn't count: paused at 3.2 km"), from the last prepare; null when it
  /// counted, nothing explains it, or never prepared.
  engine.EffortNote? effortNote({engine.Units units = engine.Units.km}) =>
      _cachedVersion == null
      ? null
      : engine.EffortNote.latest(_cached, now: _wall(), units: units);

  engine.HomeEstimates? homeEstimates({
    bool includeEvent = false,
    engine.Units units = engine.Units.km,
  }) => _cachedVersion == null
      ? null
      : engine.HomeEstimates.of(
          _cached,
          now: _wall(),
          names: names,
          hr: _hr,
          includeEvent: includeEvent,
          units: units,
        );

  /// The estimates as Home would have shown them at [then]: only the runs
  /// before it, judged as of then (the hero's race duel). Null when never
  /// prepared.
  engine.HomeEstimates? homeEstimatesAsOf(
    DateTime then, {
    bool includeEvent = false,
    engine.Units units = engine.Units.km,
  }) => _cachedVersion == null
      ? null
      : engine.HomeEstimates.of(
          [
            for (final c in _cached)
              if (c.input.date.isBefore(then)) c,
          ],
          now: _wall(then),
          names: names,
          hr: _hr,
          includeEvent: includeEvent,
          units: units,
        );

  /// Race times and VO2 for Progress and the Home line, from the last
  /// prepare; null when never prepared.
  engine.RaceEstimates? raceEstimates() => _cachedVersion == null
      ? null
      : engine.RaceEstimates.of(_cached, now: _wall(), names: names, hr: _hr);

  /// Session target paces from the last prepare (with the runner's accepted
  /// [adopted] paces); null when never prepared or with no fitness figure.
  engine.TargetPaces? targetPaces({
    Map<engine.PaceIntensity, double> adopted = const {},
    Map<engine.PaceIntensity, double> adoptedFrom = const {},
  }) => _cachedVersion == null
      ? null
      : engine.TargetPaces.of(
          _cached,
          now: _wall(),
          names: names,
          adopted: adopted,
          adoptedFrom: adoptedFrom,
          hr: _hr,
        );

  /// The run-detail line for a run whose VO2 readings all failed the
  /// effort gate (null when it counted, or never prepared). Cached per
  /// prepare and per HR yardsticks: run detail asks on every build.
  String? gateNoteFor(String runId) {
    if (_cachedVersion == null) return null;
    final hr = _hr;
    if (_gateNotes == null ||
        _gateNotesVersion != _cachedVersion ||
        _gateNotesHr != hr ||
        !identical(_gateNotesFor, _cached)) {
      _gateNotes = engine.FitnessHero.gateNotes(_cached, hr: hr);
      _gateNotesVersion = _cachedVersion;
      _gateNotesHr = hr;
      _gateNotesFor = _cached;
    }
    return _gateNotes![runId];
  }

  Map<String, String>? _gateNotes;
  String? _gateNotesVersion;
  engine.EffortHr? _gateNotesHr;
  List<engine.LiveCandidate>? _gateNotesFor;

  /// The Start card's target for [spec] (the event or a goal), from the
  /// last prepare; null for other sessions or with nothing to go on.
  engine.StartTarget? targetFor(SessionSpec? spec, {String? courseKey}) =>
      _cachedVersion == null
      ? null
      : engine.StartTarget.forSession(
          spec?.toEngine(),
          runs: _cached,
          now: _wall(),
          names: names,
          hr: _hr,
          courseKey: courseKey,
        );

  /// The engine's plan as the Pigeon struct `start()` takes.
  static LiveContext toPigeon(
    engine.LivePlan plan, {
    required DateTime builtAt,
    engine.StartTarget? target,
    bool coachingMuted = false,
  }) => LiveContext(
    target: target?.liveTargetMs == null
        ? null
        : LiveTarget(
            distanceM: target!.liveDistanceM!,
            targetMs: target.liveTargetMs!,
            predicted: target.predicted,
            source: target.sourceText,
          ),
    boards: [
      for (final b in plan.boards)
        LiveBoard(
          key: b.key,
          label: b.label,
          kind: switch (b.kind) {
            engine.LiveBoardPlanKind.distance => LiveBoardKind.distance,
            engine.LiveBoardPlanKind.intervals => LiveBoardKind.intervals,
            engine.LiveBoardPlanKind.cooper => LiveBoardKind.cooper,
            engine.LiveBoardPlanKind.distanceInTime =>
              LiveBoardKind.distanceInTime,
          },
          targetM: b.targetM,
          pbSplitsMs: b.pbSplitsMs,
          pbSplitsLabel: b.pbSplitsLabel,
          entries: [
            for (final e in b.entries)
              LiveEntry(
                runId: e.runId,
                dateMs: e.date.millisecondsSinceEpoch,
                fromStartSplitsMs: e.fromStartSplitsMs,
                liveRepPacesSecPerKm: e.liveRepPacesSecPerKm,
                cooperMinuteM: e.cooperMinuteM,
                finalMetric: e.finalMetric,
              ),
          ],
        ),
    ],
    nudges: nudgesToPigeon(plan.nudges),
    cooperCurve: plan.cooperCurve,
    cooperHistory: plan.cooperHistory,
    coachingMuted: coachingMuted,
    builtAtMs: builtAt.millisecondsSinceEpoch,
    engineVersion: engine.engineVersion,
  );

  /// CR1's plan as the Pigeon struct; the LC1 stub (version 0, no rules)
  /// when no rule has enough history.
  static NudgePlan nudgesToPigeon(engine.NudgePlanSpec? n) {
    if (n == null) return NudgePlan(version: 0);
    final fast = n.fastStart;
    final fade = n.repFade;
    final hr = n.hrDrift;
    return NudgePlan(
      version: engine.NudgePlanSpec.version,
      fastStart: fast == null
          ? null
          : FastStartRule(km1MaxMs: fast.km1MaxMs, text: fast.text),
      repFade: fade == null
          ? null
          : RepFadeRule(maxDropSecPerKm: fade.maxDropSecPerKm, text: fade.text),
      hrDrift: hr == null
          ? null
          : HrDriftRule(
              kmSamples: [
                for (final km in hr.kmSamples)
                  [
                    for (final (pace, bpm) in km) [pace, bpm],
                  ],
              ],
              bpmOver: engine.HrDriftRule.bpmOver,
              paceBand: engine.HrDriftRule.paceBand,
              firstKm: engine.HrDriftRule.firstKm,
              minSimilar: engine.HrDriftRule.minSimilar,
              text: hr.text,
            ),
      blocked: n.blocked,
    );
  }
}
