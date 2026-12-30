/// View model for the Record screen. Dart is a viewer of the Kotlin run
/// (plan §2 rule 2): everything here is rebuilt from `status()` plus the
/// event stream, so a recreated UI redraws mid-run.
///
/// Timing rule (mirrors `RecorderCore.kt`): `elapsedMs` runs through pauses,
/// the phase countdown counts active time only and arrives on every tick as
/// `phaseRemainingMs`, so nothing here extrapolates it beyond the ≤ 500 ms
/// between ticks while recording. `status()` is re-read on every state /
/// phase transition and carries `mode` and the lap list, so a recreated UI
/// rebuilds the rep ghost too.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../platform/gateway.dart';
import '../map/route_builder.dart' show GeoPoint;
import 'inrun_moments.dart';
import 'live_route.dart';
import '../platform/session_codec.dart';
import 'voice_coach_plan.dart' show CoachTarget;
import 'zone_memento.dart';

/// One-time note when native reports `FaultKind.volumeKeyUnavailable`.
const String kVolumeKeyUnavailableNote =
    "On Android 14, volume-key laps aren't available. Use the lock-screen LAP.";

/// Reason under the disabled "Volume-key lap" toggle (Start, Settings).
const String kVolumeKeyToggleReason =
    'Off on Android 14. Use the lock-screen LAP.';

/// The recorder's retrace state (native `RetraceDetector`, mirrored by
/// `RetraceDetector` in run_engine): whether the runner is back on their own
/// earlier track, how far back to the start along it, the climb and descent
/// still ahead on that stretch, and the height against the start (always
/// there once there is an elevation).
class LiveRetrace {
  const LiveRetrace({
    this.retracing = false,
    this.same = false,
    this.backToStartM,
    this.climbAheadM,
    this.descentAheadM,
    this.heightVsStartM,
  });

  static const LiveRetrace none = LiveRetrace();

  final bool retracing;

  /// Covering the old track in the same direction, not heading back.
  final bool same;
  final double? backToStartM;
  final double? climbAheadM;
  final double? descentAheadM;

  /// Metres above (+) or below (-) the start.
  final double? heightVsStartM;

  /// Heading back along the old track towards the start: the "BACK TO START"
  /// state.
  bool get headingBack => retracing && !same && backToStartM != null;
}

@immutable
class RecordingSnapshot {
  const RecordingSnapshot({
    this.state = RecorderState.idle,
    this.runId,
    this.mode = RecordMode.free,
    this.spec,
    this.phase = Phase.none,
    this.repIndex = 0,
    this.lapIndex = 0,
    this.elapsedMs = 0,
    this.lapElapsedMs = 0,
    this.phaseRemainingMs = 0,
    this.lapDistanceM = 0,
    this.totalDistanceM = 0,
    this.livePaceSecPerKm,
    this.hr,
    this.hrPaired = false,
    this.gpsAccuracyM,
    this.gpsLost = false,
    this.hadFix = false,
    this.repPaces = const [],
    this.zone = 0,
    this.zonePosition = 0.5,
    this.fault,
    this.notice,
    this.discarded = false,
    this.gpsBadSinceMs,
    this.stepMaxHr,
    this.phaseDurationMs = 0,
    this.stepIndex,
    this.stepRemainingM,
    this.goalLapMs,
    this.goalLapM,
    this.tipsMuted,
    this.autoPaused = false,
    this.elevGainM,
    this.elevLossM,
    this.gradePct,
    this.retrace = LiveRetrace.none,
    this.route,
    this.trail,
    this.questDoneId,
    this.treadmillMarks = const [],
    this.treadmillInclinePct,
    this.beltReps = const [],
    this.warmupActiveMs,
  });

  final RecorderState state;
  final String? runId;
  final RecordMode mode;

  /// The session being recorded (CONTRACT.md I1): an intervals spec runs
  /// timed phases; a Cooper or fartlek spec rides along for the file.
  final SessionSpec? spec;
  final Phase phase;

  /// 1-based rep in work / recovery; 0 in warm-up.
  final int repIndex;
  final int lapIndex;

  /// Wall time since start, pauses included.
  final int elapsedMs;
  final int lapElapsedMs;

  /// Countdown in a timed phase (active time); 0 in warm-up / cool-down / free.
  final int phaseRemainingMs;
  final double lapDistanceM;
  final double totalDistanceM;

  /// Kotlin rolling 15 s pace; null = no fix in the window.
  final double? livePaceSecPerKm;
  final int? hr;
  final bool hrPaired;
  final double? gpsAccuracyM;

  /// No usable fix right now.
  final bool gpsLost;

  /// At least one fix this run; before that the banner says "Waiting for GPS".
  final bool hadFix;

  /// Pace of each completed work rep (4x4) or lap (Laps run), s/km, for
  /// "last rep 4:46 ▲ 5 s". Empty in a Free run.
  final List<double> repPaces;

  /// HR zone 0–5 from the engine tracker (plan §18.1): hysteresis and dwell
  /// applied, so the background never flashes. 0 = no HR.
  final int zone;

  /// Where HR sits within [zone]: 0 = bottom of the zone, 1 = top. Drives the
  /// ladder pointer's height; 0.5 when there is no HR.
  final double zonePosition;

  /// Journal / storage faults the runner must see; null when fine.
  final String? fault;

  /// A one-time, non-fatal note for this run (amber banner), e.g. Android 14
  /// giving the volume keys to another app's music.
  final String? notice;

  /// The service discarded the run (`FaultKind.startFailed`): leave the screen.
  final bool discarded;

  /// Elapsed time when GPS last went weak or lost; null while it is good.
  final int? gpsBadSinceMs;

  /// Highest HR in the current step (short reps show it, plan §3.7).
  final int? stepMaxHr;

  /// Length of the current timed phase from its PhaseEvent (time or
  /// equal-time steps); 0 when untimed. The recovery ring's full circle.
  final int phaseDurationMs;

  /// Native's index into `spec.steps` (I2 TickEvent / RecorderStatus); null
  /// in warm-up, cool-down and unstructured runs.
  final int? stepIndex;

  /// Native's metres left in a distance step (I2); null for time steps.
  final double? stepRemainingM;

  /// G3: the goal step's lap once it closed (the goal reached): its active
  /// time and distance, for the "GOAL 49:12" card in the cool-down. The
  /// saved result comes from the run file (G1), not from these.
  final int? goalLapMs;
  final double? goalLapM;

  /// A GOAL run (plan §G): one step from Start, then an open cool-down.
  bool get isGoal => spec?.templateId == engine.SessionSpec.goalId;

  /// `RecorderStatus.tipsMuted` (LV2): null = no live coaching this run,
  /// false = tips on (the Mute tips button shows), true = muted this run.
  final bool? tipsMuted;

  /// `RecorderStatus.autoPaused`: [paused] and the recorder paused itself
  /// because the runner stopped (Settings → Auto-pause). False otherwise.
  final bool autoPaused;

  /// Climb and descent so far (m) and the grade over the last stretch
  /// (percent, + uphill), from the phone's barometer + GPS fusion
  /// (`RecorderStatus.elevGainM`...). Null until there is an elevation, and
  /// for the grade until a full window of distance.
  final double? elevGainM;
  final double? elevLossM;
  final double? gradePct;

  /// Retrace detection and height vs start, from the recorder
  /// ([LiveRetrace]). Native computes it, so the screen and the voice agree.
  final LiveRetrace retrace;

  /// Where the runner is on the route they are following (Follow a route):
  /// distance and climb to go, off-route, the next turn. Null when the run
  /// follows no route.
  final RouteProgress? route;

  /// The known trail this run was matched to early on (the runner has run it
  /// before), with ahead/behind the best and last run at the same distance
  /// along the trail and the turnaround point of an out-and-back. Native
  /// computes it, so the screen and the voice agree. Null until matched, and
  /// for a run on no known trail.
  final TrailProgress? trail;

  /// The quest this run completed live (native fired its beat and journaled
  /// it): the screen shows its toast once per id. Never cleared within a run.
  final String? questDoneId;

  /// Treadmill markers standing (native's), in order; empty elsewhere.
  final List<engine.TreadmillMark> treadmillMarks;

  /// A session run on a treadmill: the incline in percent as Start sent it.
  /// Null = outdoors, or a free treadmill run.
  final double? treadmillInclinePct;

  /// No GPS: a free treadmill run, or a session on the belt. The screen shows
  /// no map or GPS status and the marker strip.
  bool get indoor =>
      mode == RecordMode.treadmill || treadmillInclinePct != null;

  /// A 12-minute test on a treadmill: the active time the warm-up lasted (the
  /// first lap, ended by BEGIN TEST), so a marker's moving time maps to time in
  /// the test. Null before BEGIN TEST and outside such a test.
  final int? warmupActiveMs;

  /// The live Cooper projection on a belt, from the markers as outdoor GPS
  /// distance does it: the last marker's distance at its time into the test,
  /// through the same fade curve ([engine.CooperProjection.project], nothing
  /// before the first minute). Null before the first marker, in the warm-up
  /// and outside a belt test. Markers count from BEGIN TEST (the runner resets
  /// the treadmill's distance there), so an UNDO moves it back with the marks.
  engine.CooperEstimate? get beltCooperEstimate {
    final w = warmupActiveMs;
    if (!isCooper || !indoor || phase != Phase.work || w == null) return null;
    if (treadmillMarks.isEmpty) return null;
    final m = treadmillMarks.last;
    return engine.CooperProjection.project(
      engine.CooperCurve.defaultCurve,
      elapsedSeconds: (m.activeMs - w) / 1000,
      distanceM: m.distanceM,
    );
  }

  /// Treadmill distance reps done so far: each rep's prescribed distance and
  /// the time the REP DONE tap gave (the app cannot measure it). Oldest first.
  final List<({double distanceM, int ms})> beltReps;

  /// The last finished belt rep's speed in m/s (distance over its time); null
  /// before the first.
  double? get lastBeltRepMps {
    if (beltReps.isEmpty) return null;
    final r = beltReps.last;
    return r.ms > 0 ? r.distanceM / (r.ms / 1000) : null;
  }

  /// The run follows a route.
  bool get followsRoute => route != null;

  /// The session step being run: `spec.steps[stepIndex]` as native sends
  /// it (work and recovery steps both counted; null in warm-up, cool-down
  /// and unstructured runs). Only in the gap between a PhaseEvent and the
  /// next tick (≤ 1 s, native sends the new index with that tick) is it
  /// looked up by phase and rep.
  SessionStep? get currentStep {
    final s = spec;
    if (s == null || !timed) return null;
    final i = stepIndex;
    if (i != null) return i >= 0 && i < s.steps.length ? s.steps[i] : null;
    final kind = phase == Phase.work ? StepKind.work : StepKind.recovery;
    for (final st in s.steps) {
      if (st.kind == kind && st.repIndex == repIndex) return st;
    }
    return null;
  }

  /// The current step ends by distance (plan §3.6).
  bool get distanceStep => currentStep?.target == TargetKind.distance;

  /// Metres left in a distance step: native's [stepRemainingM], measured
  /// from the exact boundary (the app's lap distance starts at the tick
  /// after an auto lap, so it would read high by up to one sample). Before
  /// the new step's first tick it is the whole step. Never negative, never
  /// extrapolated (W3).
  double? get metresToGo {
    final st = currentStep;
    if (st == null || st.target != TargetKind.distance) return null;
    final native = stepRemainingM;
    if (native == null) return st.value.toDouble();
    return native.clamp(0, st.value.toDouble());
  }

  /// Short reps (< 60 s, e.g. 30/30s): HR lags, so the vitals row shows the
  /// step's max HR (plan §3.7, A8).
  bool get shortReps => spec?.cueProfile == CueProfile.short;

  /// The session has distance steps: BEGIN REPS waits for a GPS fix (W3).
  bool get needsGps =>
      spec?.steps.any((s) => s.target == TargetKind.distance) ?? false;

  /// END REP (A8, plan §3.6 W3): a distance step with GPS weak or lost for
  /// more than 10 s. Never on a goal or the event (#75 review P2): one tap
  /// would close a Half or Marathon lap early; its distance waits for GPS.
  bool get showEndRep =>
      recording &&
      distanceStep &&
      !isGoal &&
      spec?.templateId != engine.SessionSpec.parkrunId &&
      gpsBadSinceMs != null &&
      elapsedMs - gpsBadSinceMs! > 10000;

  /// Fartlek is a Laps run carrying the fartlek session (plan §3.5).
  bool get fartlek => spec?.templateId == 'fartlek';

  /// The Bronco test (manual sets, founder 28-Sep): a Laps run carrying
  /// the bronco session; the runner's LAP taps end its 5 sets.
  bool get bronco => spec?.templateId == 'bronco';

  /// Timed interval phases (warm-up, reps, recoveries, cool-down).
  bool get isPreset => mode == RecordMode.intervals && spec != null;

  /// A 12-minute test (C1, A5): warm-up, BEGIN TEST, 12:00, cool-down.
  bool get isCooper => mode == RecordMode.cooper && spec != null;
  int get reps => isPreset ? spec!.repCount : 0;

  /// This rep's recovery length in ms; 0 when not timed.
  int get recoveryMs =>
      (spec?.timedSeconds(StepKind.recovery, repIndex) ?? 0) * 1000;

  /// Free runs have no lap input at all (plan §18.2).
  bool get lapsEnabled => switch (mode) {
    RecordMode.intervals || RecordMode.laps => true,
    RecordMode.free ||
    RecordMode.cooper ||
    RecordMode.trail ||
    RecordMode.treadmill => false,
  };
  bool get recording => state == RecorderState.recording;
  bool get paused => state == RecorderState.paused;
  bool get active => recording || paused;
  bool get timed => phase == Phase.work || phase == Phase.recovery;
  bool get strapDropped => hrPaired && hr == null;

  /// Accuracy worse than 20 m is the amber state (design brief §4.4).
  bool get gpsWeak => gpsAccuracyM != null && gpsAccuracyM! > 20;
  double? get lastRepPaceSecPerKm => repPaces.isEmpty ? null : repPaces.last;

  RecordingSnapshot copyWith({
    RecorderState? state,
    String? runId,
    RecordMode? mode,
    SessionSpec? spec,
    Phase? phase,
    int? repIndex,
    int? lapIndex,
    int? elapsedMs,
    int? lapElapsedMs,
    int? phaseRemainingMs,
    double? lapDistanceM,
    double? totalDistanceM,
    double? livePaceSecPerKm,
    bool clearPace = false,
    int? hr,
    bool clearHr = false,
    bool? hrPaired,
    double? gpsAccuracyM,
    bool clearGps = false,
    bool? gpsLost,
    bool? hadFix,
    List<double>? repPaces,
    int? zone,
    double? zonePosition,
    String? fault,
    bool clearFault = false,
    String? notice,
    bool? discarded,
    int? gpsBadSinceMs,
    bool clearGpsBad = false,
    int? stepMaxHr,
    bool clearStepMaxHr = false,
    int? phaseDurationMs,
    int? stepIndex,
    bool clearStepIndex = false,
    double? stepRemainingM,
    bool clearStepRemainingM = false,
    int? goalLapMs,
    double? goalLapM,
    bool? tipsMuted,
    bool clearTipsMuted = false,
    bool? autoPaused,
    double? elevGainM,
    double? elevLossM,
    double? gradePct,
    bool clearGrade = false,
    LiveRetrace? retrace,
    RouteProgress? route,
    bool clearRoute = false,
    TrailProgress? trail,
    bool clearTrail = false,
    String? questDoneId,
    List<engine.TreadmillMark>? treadmillMarks,
    double? treadmillInclinePct,
    List<({double distanceM, int ms})>? beltReps,
    int? warmupActiveMs,
  }) => RecordingSnapshot(
    state: state ?? this.state,
    runId: runId ?? this.runId,
    mode: mode ?? this.mode,
    spec: spec ?? this.spec,
    phase: phase ?? this.phase,
    repIndex: repIndex ?? this.repIndex,
    lapIndex: lapIndex ?? this.lapIndex,
    elapsedMs: elapsedMs ?? this.elapsedMs,
    lapElapsedMs: lapElapsedMs ?? this.lapElapsedMs,
    phaseRemainingMs: phaseRemainingMs ?? this.phaseRemainingMs,
    lapDistanceM: lapDistanceM ?? this.lapDistanceM,
    totalDistanceM: totalDistanceM ?? this.totalDistanceM,
    livePaceSecPerKm: clearPace
        ? null
        : (livePaceSecPerKm ?? this.livePaceSecPerKm),
    hr: clearHr ? null : (hr ?? this.hr),
    hrPaired: hrPaired ?? this.hrPaired,
    gpsAccuracyM: clearGps ? null : (gpsAccuracyM ?? this.gpsAccuracyM),
    gpsLost: gpsLost ?? this.gpsLost,
    hadFix: hadFix ?? this.hadFix,
    repPaces: repPaces ?? this.repPaces,
    zone: zone ?? this.zone,
    zonePosition: zonePosition ?? this.zonePosition,
    fault: clearFault ? null : (fault ?? this.fault),
    notice: notice ?? this.notice,
    discarded: discarded ?? this.discarded,
    gpsBadSinceMs: clearGpsBad ? null : (gpsBadSinceMs ?? this.gpsBadSinceMs),
    stepMaxHr: clearStepMaxHr ? null : (stepMaxHr ?? this.stepMaxHr),
    phaseDurationMs: phaseDurationMs ?? this.phaseDurationMs,
    stepIndex: clearStepIndex ? null : (stepIndex ?? this.stepIndex),
    stepRemainingM: clearStepRemainingM
        ? null
        : (stepRemainingM ?? this.stepRemainingM),
    goalLapMs: goalLapMs ?? this.goalLapMs,
    goalLapM: goalLapM ?? this.goalLapM,
    tipsMuted: clearTipsMuted ? null : (tipsMuted ?? this.tipsMuted),
    autoPaused: autoPaused ?? this.autoPaused,
    elevGainM: elevGainM ?? this.elevGainM,
    elevLossM: elevLossM ?? this.elevLossM,
    gradePct: clearGrade ? null : (gradePct ?? this.gradePct),
    retrace: retrace ?? this.retrace,
    route: clearRoute ? null : (route ?? this.route),
    trail: clearTrail ? null : (trail ?? this.trail),
    questDoneId: questDoneId ?? this.questDoneId,
    treadmillMarks: treadmillMarks ?? this.treadmillMarks,
    treadmillInclinePct: treadmillInclinePct ?? this.treadmillInclinePct,
    beltReps: beltReps ?? this.beltReps,
    warmupActiveMs: warmupActiveMs ?? this.warmupActiveMs,
  );
}

/// A live place on the goal's board (`CompareEvent` of kind `place`): the gap
/// to the run above, or, in 1st, to the run below.
@immutable
class LivePlace {
  const LivePlace({
    required this.rank,
    required this.of,
    this.behindMs,
    this.clearMs,
    this.avgSecPerKm,
    this.lone = 'your best',
  });

  factory LivePlace.of(CompareEvent e) => LivePlace(
    rank: e.rank,
    of: e.of,
    behindMs: e.deltaMs,
    clearMs: e.value?.round(),
    avgSecPerKm: e.deltaSecPerKm,
    lone: e.text.isEmpty ? 'your best' : e.text,
  );

  final int rank;
  final int of;
  final int? behindMs;
  final int? clearMs;

  /// The run's own average, pauses out (as the voice says it).
  final double? avgSecPerKm;

  /// What the only other run is called when [of] is 2.
  final String lone;

  static String ordinal(int n) {
    final teen = n % 100 >= 11 && n % 100 <= 13;
    return '$n${teen ? 'TH' : switch (n % 10) {
            1 => 'ST',
            2 => 'ND',
            3 => 'RD',
            _ => 'TH',
          }}';
  }

  String get place => ordinal(rank);

  /// "20 s", "1:20".
  String get gap {
    final s = ((behindMs ?? clearMs ?? 0) / 1000).round();
    return s < 60
        ? '$s s'
        : '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// "behind 2nd", "clear of 2nd"; one other run is [lone].
  String get against {
    final other = of <= 2
        ? lone
        : ordinal(behindMs != null ? rank - 1 : rank + 1).toLowerCase();
    return behindMs != null
        ? 'behind $other'
        : of <= 2
        ? 'ahead of $other'
        : 'clear of $other';
  }

  @override
  bool operator ==(Object other) =>
      other is LivePlace &&
      other.rank == rank &&
      other.of == of &&
      other.behindMs == behindMs &&
      other.clearMs == clearMs &&
      other.avgSecPerKm == avgSecPerKm &&
      other.lone == lone;

  @override
  int get hashCode =>
      Object.hash(rank, of, behindMs, clearMs, avgSecPerKm, lone);
}

class RecordingController extends ChangeNotifier {
  RecordingController(
    this._gateway, {
    DateTime Function()? now,
    engine.HrZones Function()? zones,
    ZoneMementoStore? zoneMemento,
  }) : _now = now ?? DateTime.now,
       _zones = zones ?? (() => engine.HrZones.percentMax(190)),
       _zoneMemento = zoneMemento ?? MemoryZoneMementoStore() {
    moment.addListener(_holdCompare);
  }

  final RecorderGateway _gateway;
  final DateTime Function() _now;

  /// The chosen HR zones (Settings; share of the resolved max HR by default),
  /// read when a run starts or the screen re-attaches; a mid-run settings
  /// change applies on the next run.
  final engine.HrZones Function() _zones;

  /// The engine's zone tracker (plan §18.1): hysteresis, dwell, loss and
  /// first-sample rules live there, fixture-tested; this only feeds ticks.
  engine.HrZoneTracker? _tracker;

  /// Last zone of the live run on disk, for a recreated isolate (W4).
  final ZoneMementoStore _zoneMemento;

  RecordingSnapshot _snap = const RecordingSnapshot();
  RecordingSnapshot get snapshot => _snap;

  /// The pace this run aims at (goal pace, or a plan session's True Pace
  /// estimate), set by Start before every run: the target band on the run
  /// screen. Null = none (Free runs, and a recovered run's unknown plan).
  CoachTarget? coachTarget;

  /// Bumps on every lap from any source, so the LAP ring (M2) also confirms
  /// notification and volume-key laps.
  final ValueNotifier<int> lapPulse = ValueNotifier(0);

  /// Bumps when a work rep ends (M3 invert + long pulse).
  final ValueNotifier<int> repCompletePulse = ValueNotifier(0);

  /// Bumps when a recovery ends ("Rep n, go": single pulse).
  final ValueNotifier<int> repStartPulse = ValueNotifier(0);

  /// The latest live "you vs you" compare (Phase 4 §3.2, LV1), for the overlay
  /// card (LV2). Muted tips still arrive here; `overlay` false = voice only.
  final ValueNotifier<CompareEvent?> lastCompare = ValueNotifier(null);

  /// Where the runner stands on the goal's board right now; null with no
  /// board to race, or before the first 500 m.
  final ValueNotifier<LivePlace?> livePlace = ValueNotifier(null);

  /// The in-run moment due now (km / mile, rep done, halfway, last 400 m,
  /// goal reached), for the record screen's overlay. Set per event; the
  /// overlay shows each for about 1.5 s on its own clock.
  final ValueNotifier<InrunMoment?> moment = ValueNotifier(null);
  final InrunMomentDetector _moments = InrunMomentDetector();

  /// The open mid-run two-button coach prompt, for the record screen's buttons
  /// (null = none). Set when native opens one, cleared when it is answered or
  /// times out (native owns the 8 s clock; a safety timer here only covers a
  /// lost event). While one is open no moment overlay is shown.
  final ValueNotifier<PromptEvent?> prompt = ValueNotifier(null);
  int? _promptDeadlineMs;

  /// The highest prompt id this run that was answered, resolved or expired
  /// here. A status snapshot built just before native resolved can land after
  /// the answer (replies and events are not ordered): it must not bring that
  /// prompt's buttons back. Ids only grow within a run.
  int _promptClosedId = 0;

  /// The runner tapped option [index] of the open prompt: the buttons go at
  /// once, the recorder applies the choice.
  void answerPrompt(int index) {
    final p = prompt.value;
    if (p == null) return;
    _closePrompt(p.id);
    unawaited(_gateway.answerPrompt(p.id, index));
  }

  void _openPrompt(PromptEvent e) {
    // Already answered or resolved here: a stale snapshot or a late event.
    if (e.id <= _promptClosedId) return;
    moment.value = null; // never stacked on a moment
    prompt.value = e;
    // The window starts once the question is said (leadMs) and waits through a pause (_expirePrompt stretches
    // this while paused); this only covers a lost resolved event.
    _promptDeadlineMs =
        (_lastTickElapsedMs ?? 0) + e.leadMs + e.timeoutMs + 2000;
    _promptLastMs = _lastTickElapsedMs;
  }

  int? _promptLastMs;

  CoachTarget? _baseCoachTarget;
  bool _oneRepTarget = false;

  /// The voice coach's target moved (push tightens, ease off loosens, only while the runner is within reach of it):
  /// the screen's band follows, so screen and voice agree. [oneRep] = it lasts the next rep only (cleared when that
  /// rep's work phase ends).
  void _applyTargetFactor(double factor, bool oneRep) {
    final base = _baseCoachTarget ??= coachTarget;
    if (base == null) return;
    coachTarget = factor == 1.0
        ? base
        : CoachTarget(
            paceSecPerKm: base.paceSecPerKm * factor,
            slowerIsFine: base.slowerIsFine,
            bandSecPerKm: base.bandSecPerKm,
          );
    _oneRepTarget = oneRep && factor != 1.0;
    _oneRepSeenWork = false;
  }

  bool _oneRepSeenWork = false;

  /// Ease off on a goal run lets the target go, pace as well as time: the
  /// screen's target band (the goal's pace) goes with it. The pace dial is
  /// the run's own average and stays.
  void _dropTargetBand() {
    if (coachTarget == null && _baseCoachTarget == null) return;
    coachTarget = null;
    _baseCoachTarget = null;
    _oneRepTarget = false;
    notifyListeners();
  }

  /// A rep-only target ends with the work phase it was for.
  void _endOneRepTarget(Phase phase) {
    if (!_oneRepTarget) return;
    if (phase == Phase.work) {
      _oneRepSeenWork = true;
    } else if (_oneRepSeenWork) {
      _oneRepTarget = false;
      _oneRepSeenWork = false;
      final base = _baseCoachTarget;
      if (base != null) coachTarget = base;
    }
  }

  /// A lost resolved event cannot strand the buttons: past the window and a
  /// 2 s grace (the next event of any kind finds it) they go.
  void _expirePrompt() {
    final due = _promptDeadlineMs;
    final at = _lastTickElapsedMs;
    if (due == null || at == null) return;
    final last = _promptLastMs ?? at;
    _promptLastMs = at;
    // The window waits while the run is paused (a runner at the lights can still answer): so does this.
    final deadline = _snap.paused ? due + (at - last) : due;
    _promptDeadlineMs = deadline;
    if (at > deadline) _closePrompt(prompt.value?.id);
  }

  /// Prompt [id] is done here (answered, resolved or expired): its buttons go
  /// and never come back for it.
  void _closePrompt(int? id) {
    if (id != null && id > _promptClosedId) _promptClosedId = id;
    if (id == null || prompt.value?.id == id) _clearPrompt();
  }

  void _clearPrompt() {
    _promptDeadlineMs = null;
    _promptLastMs = null;
    prompt.value = null;
  }

  /// The runner's units for the moment text (a km or a mile); the screen
  /// keeps it current.
  Units momentUnits = Units.km;

  /// The units this run started in (treadmill chips are laid out in them, so
  /// a mid-run Settings change cannot misalign the marks). Null until Start
  /// sets it, or the screen on a resumed run.
  Units? runUnits;

  void _detectMoment() {
    // A feature of the display, never of the run: a failure here drops the
    // moment, not the event.
    try {
      // Cut off by a pause: gone for good, even if no frame shows the pause.
      if (_snap.paused) moment.value = null;
      if (!_snap.recording) return;
      final m = _moments.observe(_snap, momentUnits, eased: easedGoal);
      // A prompt owns the screen: the moment is dropped, never stacked on it.
      if (m != null && prompt.value == null) moment.value = m;
    } catch (_) {}
  }

  /// The goal reached in a GOAL run (§G), for the "GOAL 49:12" lock card (G3).
  final ValueNotifier<GoalEvent?> lastGoal = ValueNotifier(null);

  /// The route so far for the MAP view. Always fed (a delta is a handful of
  /// numbers); only the map widget costs anything, and it exists only while
  /// MAP is showing.
  final LiveRouteTrack liveRoute = LiveRouteTrack();
  Future<void>? _routeSync;

  /// Fills any hole in [liveRoute] from native (a recreated screen, a missed
  /// event). Best effort: a failure leaves the route as it is.
  Future<void> syncRoute() {
    final running = _routeSync;
    if (running != null) return running;
    final f = _syncRoute();
    _routeSync = f;
    // After the assignment, so a synchronous failure still resets it.
    unawaited(
      f.whenComplete(() {
        if (identical(_routeSync, f)) _routeSync = null;
      }),
    );
    return f;
  }

  Future<void> _syncRoute() async {
    try {
      final pts = await _gateway.routeSince(liveRoute.count);
      liveRoute.apply(liveRoute.count, pts);
      // After a restore Start's route is gone from memory: native has it.
      if (_snap.followsRoute && followedRoute == null) {
        followedRoute = await _gateway.followedRoute();
        if (followedRoute != null) notifyListeners();
      }
    } catch (_) {
      // The map is optional; recording does not depend on this read.
    }
  }

  /// When [lastCompare] arrived: a card older than 2 s is never shown (a
  /// screen that wakes or is recreated late drops it, A10.1).
  DateTime? lastCompareAt;

  DateTime? _momentAt;

  /// The in-run moment clears the page, the compare card included, so the
  /// card's 2 s stop while one is up: a km split still gets its full time.
  void _holdCompare() {
    final now = _now();
    final from = _momentAt;
    // Each moment counts by itself, one replacing another included.
    _momentAt = moment.value == null ? null : now;
    final at = lastCompareAt;
    if (from == null || at == null) return;
    final held = now.difference(at.isAfter(from) ? at : from);
    // Never longer than a moment lasts: with the screen off its animation
    // stops, and an old split must not come back when the phone wakes.
    lastCompareAt = at.add(held < kMomentShownFor ? held : kMomentShownFor);
  }

  /// The controller's clock ([lastCompareAt] is on it).
  DateTime now() => _now();

  StreamSubscription<RecorderEvent>? _sub;

  /// Cumulative distance at the previous lap, for the lap distance delta.
  double _lastLapDistanceM = 0;

  /// Manual laps shown at the press (`LapPendingEvent`) whose `LapEvent`
  /// has not landed yet: lap index -> the phase that lap closes, so its pace
  /// is attributed by the lap, never by what arrived first.
  final Map<int, Phase> _pendingLaps = {};

  /// Per pending lap: re-read `status()` if its LapEvent never lands.
  final Map<int, Timer> _reconcile = {};

  /// The LapEvent follows within one tick (≤ 1 s); past this, trust status().
  static const Duration lapReconcileAfter = Duration(seconds: 3);
  DateTime? _lastTickAt;
  Future<void>? _refreshing;

  /// Subscribe and redraw from `status()`; safe to call again after the
  /// Activity is recreated.
  Future<void> attach() async {
    _sub ??= _gateway.events.listen(_onEvent);
    if (_tracker == null) {
      // Recreated isolate (W4): `status()` carries no HR, so the last zone
      // comes from the memento the previous isolate wrote for this run.
      // Seed the tracker and paint that zone before the first tick.
      final status = await _gateway.status();
      final m = await _zoneMemento.load();
      final live =
          status.state == RecorderState.recording ||
          status.state == RecorderState.paused;
      if (live && m != null && m.runId == status.runId && m.zone > 0) {
        _tracker = engine.HrZoneTracker.seeded(
          zones: _zones(),
          zone: m.zone,
          hr: m.hr,
          atMs: m.elapsedMs,
        );
        _snap = _snap.copyWith(
          zone: m.zone,
          zonePosition: m.hr == null
              ? null
              : _zones().positionInZone(m.zone, m.hr!),
          runId: status.runId,
        );
        notifyListeners();
      } else {
        _tracker = engine.HrZoneTracker(zones: _zones());
      }
    }
    await refreshStatus();
  }

  /// One in-flight read at a time; a burst of transitions coalesces.
  Future<void> refreshStatus() {
    return _refreshing ??= _readStatus().whenComplete(() => _refreshing = null);
  }

  Future<void> _readStatus() async {
    final s = await _gateway.status();
    // #90: the paused notification's "tap to finish" bumps a count that is
    // never cleared. A rise while paused is a request for the finish
    // screen; a rise seen while recording (resumed since) is not.
    // #91: native's pause start is the truth (it survives a new isolate,
    // e.g. a cold start from "tap to finish"); the local one fills in
    // only until the first status read.
    final pausedAt = s.pausedAtElapsedMs;
    if (pausedAt != null) _pausedAtMs = pausedAt;
    // A prompt the event missed (a screen that re-attached mid-question): its buttons come back from the snapshot.
    final open = s.prompt;
    if (open != null && prompt.value == null) _openPrompt(open);
    final finish = s.finishRequests ?? 0;
    if (finish > _finishSeen) {
      _finishSeen = finish;
      if (s.state == RecorderState.paused) _finishPending = true;
    }
    if (s.laps.isNotEmpty) {
      final last = s.laps.last;
      _lastLapDistanceM = last.distanceM;
    }
    _keepGoalFromStatus(s);
    // A goal's first lap is the goal step (no warm-up): after a restore the
    // cool-down card still has it.
    final goalLap = s.spec?.templateId == engine.SessionSpec.goalId
        ? s.laps.firstOrNull
        : null;
    _snap = _snap.copyWith(
      state: s.state,
      runId: s.runId,
      mode: s.state == RecorderState.idle ? _snap.mode : s.mode,
      spec: s.spec,
      repPaces: repPacesFromLaps(
        s.laps,
        s.mode == RecordMode.intervals ? s.spec : null,
      ),
      phase: s.phase,
      repIndex: s.repIndex,
      lapIndex: s.lapIndex,
      elapsedMs: s.elapsedMs,
      phaseRemainingMs: s.phaseRemainingMs,
      stepIndex: s.stepIndex,
      clearStepIndex: s.stepIndex == null,
      stepRemainingM: s.stepRemainingM,
      clearStepRemainingM: s.stepRemainingM == null,
      tipsMuted: s.tipsMuted,
      clearTipsMuted: s.tipsMuted == null,
      treadmillMarks: marksFromFlat(s.treadmillMarks),
      treadmillInclinePct: s.treadmillInclinePct,
      beltReps: s.treadmillInclinePct != null && s.mode == RecordMode.intervals
          ? beltRepsFromLaps(s.laps, s.spec)
          : const [],
      warmupActiveMs:
          s.treadmillInclinePct != null &&
              s.mode == RecordMode.cooper &&
              s.laps.isNotEmpty
          ? s.laps.first.activeMs
          : null,
      autoPaused: s.autoPaused ?? false,
      elevGainM: s.elevGainM,
      elevLossM: s.elevLossM,
      gradePct: s.gradePct,
      clearGrade: s.gradePct == null,
      retrace: LiveRetrace(
        retracing: s.retracing ?? false,
        same: s.retraceSame ?? false,
        backToStartM: s.backToStartM,
        climbAheadM: s.climbAheadM,
        descentAheadM: s.descentAheadM,
        heightVsStartM: s.heightVsStartM,
      ),
      route: s.route,
      clearRoute: s.route == null,
      trail: s.trail,
      clearTrail: s.trail == null,
      questDoneId: s.questDoneId,
      hrPaired: s.hrConnected || _snap.hrPaired,
      goalLapMs: goalLap?.activeMs,
      goalLapM: goalLap?.distanceM,
      gpsLost:
          !(s.mode == RecordMode.treadmill || s.treadmillInclinePct != null) &&
          !s.gpsFix,
      hadFix: _snap.hadFix || s.gpsFix,
      fault: s.journalOk ? null : 'Journal write failed',
      clearFault: s.journalOk,
    );
    _detectMoment();
    _expirePrompt();
    notifyListeners();
  }

  Future<StartResult> start(
    RecordMode mode,
    SessionSpec? spec,
    Units units, {
    LiveContext? liveContext,
    FollowRoute? route,
    double? treadmillInclinePct,
  }) async {
    momentUnits = units;
    final result = await _gateway.start(
      mode,
      spec,
      units,
      liveContext: liveContext,
      route: route,
      treadmillInclinePct: treadmillInclinePct,
    );
    if (result.error == null) {
      // A goal run's target as Start showed it, kept to go with the run (the
      // companion debrief judges the finish against it).
      final shown = liveContext?.target;
      _goal = shown != null && spec != null && spec.toEngine().isGoal
          ? engine.GoalTargetRecord(
              targetMs: shown.targetMs,
              source: shown.source,
            )
          : null;
      _goalRunId = result.runId;
    }
    if (result.error == null || result.error == StartError.alreadyRunning) {
      _reset(mode, spec, treadmillInclinePct: treadmillInclinePct);
      runUnits = units;
      // The planned line for the map: native streams only what the runner has run.
      followedRoute = route;
      await attach();
    }
    return result;
  }

  engine.GoalTargetRecord? _goal;
  String? _goalRunId;

  /// A goal run restored after a kill (this process never saw Start): native
  /// still has the target Start's context carried and whether the runner
  /// chose ease off (the journal), so the run keeps both for its first
  /// upload and the screen stops naming the target. A run this process
  /// started keeps Start's own record (it has the source too); native's
  /// ease off only adds to it.
  void _keepGoalFromStatus(RecorderStatus s) {
    final id = s.runId;
    final live =
        s.state == RecorderState.recording || s.state == RecorderState.paused;
    if (id == null || !live) return;
    final eased = s.goalEased ?? false;
    if (_goalRunId != id) {
      final ms = s.goalTargetMs;
      _goal = ms != null && ms > 0
          ? engine.GoalTargetRecord(targetMs: ms, eased: eased)
          : null;
      _goalRunId = id;
    } else if (eased) {
      _goal = _goal?.withEased();
    }
    if (eased) _dropTargetBand();
  }

  /// The live run is a goal run the runner eased off on: from then it is an
  /// easy run (label, no target, no grading against it). Survives a restore
  /// ([_keepGoalFromStatus]).
  bool get easedGoal {
    final id = _snap.runId;
    return id != null && id == _goalRunId && (_goal?.eased ?? false);
  }

  /// The goal target run [runId] raced: Start's number and source, and the
  /// whether an ease off let it go (see [PromptResolvedEvent.eased]).
  /// Null for any other run, a run this process did not start, or none.
  engine.GoalTargetRecord? goalTargetOf(String runId) =>
      runId == _goalRunId ? _goal : null;

  /// The route this run follows, for the map to draw under the runner's
  /// track: what Start sent, or read back from native after a restore
  /// ([syncRoute]). Null for none.
  FollowRoute? followedRoute;

  List<GeoPoint>? _plan;
  FollowRoute? _planFor;

  /// [followedRoute] as map points, made once per route (the map reads it on
  /// every rebuild).
  List<GeoPoint>? get followedPlan {
    final r = followedRoute;
    if (r == null) return null;
    if (!identical(r, _planFor)) {
      _planFor = r;
      _plan = [
        for (var i = 0; i + 1 < r.latLon.length; i += 2)
          GeoPoint(r.latLon[i], r.latLon[i + 1]),
      ];
    }
    return _plan;
  }

  /// After `resumeRecovered` succeeded on the gateway.
  Future<void> attachResumed(RecordMode mode) async {
    _reset(mode, null);
    await attach();
  }

  void _reset(
    RecordMode mode,
    SessionSpec? spec, {
    double? treadmillInclinePct,
  }) {
    runUnits = null;
    liveRoute.clear();
    followedRoute = null;
    _lastLapDistanceM = 0;
    _finishSeen = 0;
    _finishPending = false;
    _clearPending();
    moment.value = null; // nor a moment
    _clearPrompt(); // nor a prompt
    _promptClosedId = 0; // prompt ids start again at 1 each run
    _baseCoachTarget = null; // nor a moved target band
    _oneRepTarget = false;
    _oneRepSeenWork = false;
    lastCompare.value = null; // never a card from the previous run
    livePlace.value = null;
    lastCompareAt = null;
    _tracker = engine.HrZoneTracker(zones: _zones());
    _snap = RecordingSnapshot(
      mode: mode,
      spec: switch (mode) {
        RecordMode.intervals || RecordMode.cooper || RecordMode.laps => spec,
        RecordMode.free || RecordMode.treadmill || RecordMode.trail => null,
      },
      hrPaired: _snap.hrPaired,
      treadmillInclinePct: treadmillInclinePct,
    );
  }

  /// No-op in a Free run (plan §18.2: lap input disabled; the service would
  /// ignore it too, this just avoids the round trip).
  Future<void> lap() =>
      _snap.lapsEnabled ? _gateway.lap(LapSource.button) : Future.value();

  /// BEGIN REPS (BEGIN TEST for a 12-minute test) in warm-up; nothing
  /// otherwise. A session with distance steps waits for a GPS fix (plan
  /// §3.6 W3), so the first rep can end; so does the test, whose result is
  /// its distance.
  Future<void> startReps() =>
      (_snap.isPreset || _snap.isCooper) &&
          _snap.phase == Phase.warmup &&
          !((_snap.needsGps || _snap.isCooper) && _snap.gpsLost)
      ? _gateway.startReps()
      : Future.value();

  /// END REP (distance step, GPS weak or lost > 10 s): ends the step as a
  /// manual lap; the engine flags the rep if the gap was long (W3).
  Future<void> endRep() =>
      _snap.distanceStep ? _gateway.lap(LapSource.button) : Future.value();
  int _finishSeen = 0;
  bool _finishPending = false;

  /// True once per "tap to finish" from the paused notification (#90),
  /// cold start included: the record screen then opens its finish screen.
  bool takeFinishRequest() {
    final r = _finishPending;
    _finishPending = false;
    return r;
  }

  /// "Mute tips" for this run (LV2): native stops the compare speech and
  /// nudges and answers with a state event, so `tipsMuted` turns true (the
  /// button and the card go). Shown only while tips are on.
  Future<void> muteTips() =>
      _snap.tipsMuted == false ? _gateway.muteTips() : Future.value();
  Future<void> pause() {
    // On top of an auto-pause this makes it the runner's pause; it still
    // began at the auto-pause (native keeps that start, #91).
    _pausedAtMs ??= displayElapsedMs;
    _pausePending = true;
    return _gateway.pause().catchError((Object e) {
      _pausePending = false;
      if (!_snap.paused) _pausedAtMs = null;
      throw e;
    });
  }

  Future<void> resume() {
    _pausePending = false;
    return _gateway.resume();
  }

  int? _repDoneAtMs;
  int _repDoneLapIndex = -1;

  /// How long UNDO REP DONE stays up after a tap (native keeps it 60 s).
  static const Duration repUndoWindow = Duration(seconds: 15);

  /// A distance rep or distance recovery on a treadmill: REP DONE (the
  /// runner's double-tap, "the treadmill shows it") ends the step as a lap.
  bool get canRepDone => _snap.indoor && _snap.distanceStep && _snap.recording;

  /// UNDO REP DONE is up: a tap ended a step less than [repUndoWindow] ago and
  /// nothing has ended one since.
  bool get repUndoAvailable {
    final at = _repDoneAtMs;
    return at != null &&
        _snap.indoor &&
        _snap.recording &&
        _snap.lapIndex == _repDoneLapIndex + 1 &&
        displayElapsedMs - at < repUndoWindow.inMilliseconds;
  }

  /// REP DONE: the step ends now, at its prescribed distance; its time is the
  /// time of the tap. Journaled natively as the lap, so a kill keeps it.
  Future<void> repDone() async {
    if (!canRepDone) return;
    final before = _snap.lapIndex;
    await _gateway.lap(LapSource.button);
    _repDoneAtMs = displayElapsedMs;
    _repDoneLapIndex = before;
    notifyListeners();
  }

  /// UNDO REP DONE: takes the tap back (native checks it is still the latest).
  Future<void> undoRepDone() async {
    if (!repUndoAvailable) return;
    _repDoneAtMs = null;
    await _gateway.undoRepDone();
    await refreshStatus();
  }

  /// Treadmill: marks the marker at [distanceM] as reached now. Native stamps
  /// the moving time and journals it; this only shows what native answers.
  Future<void> addMark(double distanceM) async {
    final flat = await _gateway.addTreadmillMark(distanceM);
    _snap = _snap.copyWith(treadmillMarks: marksFromFlat(flat));
    notifyListeners();
  }

  /// Treadmill: UNDO the latest marker.
  Future<void> undoMark() async {
    final flat = await _gateway.undoTreadmillMark();
    _snap = _snap.copyWith(treadmillMarks: marksFromFlat(flat));
    notifyListeners();
  }

  /// TOTAL when the current pause began: native's (#91) from the last
  /// status read, else the in-app PAUSE / STOP or a pause seen on a tick;
  /// null while recording. A run stopped
  /// while paused ends here (#88), so the finish screen shows this.
  ///
  /// Also valid once pause() has been answered but native's state event has
  /// not landed yet, else the finish screen read null there and fell back to
  /// a clock that keeps running through the pause (treadmill, 7-Nov).
  int? get pausedAtElapsedMs =>
      (_snap.paused || _pausePending) ? _pausedAtMs : null;
  int? _pausedAtMs;
  bool _pausePending = false;

  void _trackPause(RecorderState next) {
    if (next == RecorderState.recording) {
      _pausedAtMs = null;
      _pausePending = false;
    } else if (next == RecorderState.paused && _snap.recording) {
      _pausedAtMs ??= _snap.elapsedMs;
    }
  }

  /// DISCARD on the finish screen (confirmed): the live run is dropped, no
  /// run file, journal deleted (native). Throws what the platform throws.
  Future<void> discard() async {
    final id = _snap.runId;
    if (id != null) onDiscardBegin?.call(id);
    try {
      await _gateway.discard();
    } catch (_) {
      if (id != null) onDiscardEnd?.call(id, false);
      rethrow;
    }
    unawaited(_zoneMemento.save(null));
    liveRoute.clear();
    if (id != null) onDiscardEnd?.call(id, true);
    _snap = _snap.copyWith(state: RecorderState.idle);
    notifyListeners();
  }

  /// A confirmed live-run discard is about to run / has finished ([ok]
  /// false = it failed and the run goes on). One observer: the Health
  /// Supreme sibling signal, which must tell a discard from a finish.
  void Function(String runId)? onDiscardBegin;
  void Function(String runId, bool ok)? onDiscardEnd;

  /// Throws what the platform throws; the screen decides what to show.
  Future<String?> stop() async {
    final id = await _gateway.stop();
    unawaited(_zoneMemento.save(null));
    liveRoute.clear();
    _snap = _snap.copyWith(state: RecorderState.idle);
    notifyListeners();
    return id;
  }

  /// Elapsed / remaining interpolated between ≤ 2 Hz ticks so the timer
  /// digits change every second even when the service is coarse. Frozen
  /// while paused.
  int get displayElapsedMs => _snap.elapsedMs + _sinceTickMs();

  int get displayRemainingMs =>
      (_snap.phaseRemainingMs - _sinceTickMs()).clamp(0, 1 << 31);

  int get displayLapElapsedMs => _snap.lapElapsedMs + _sinceTickMs();

  /// This lap's active time: its wall time minus the pauses inside it (the
  /// K1 projection must not count a paused minute as running). Counted
  /// from the ticks while paused; resets at each lap.
  int get displayLapActiveMs =>
      (displayLapElapsedMs - _lapPausedMs).clamp(0, 1 << 31);
  int _lapPausedMs = 0;
  int? _lastTickElapsedMs;

  int _sinceTickMs() {
    final at = _lastTickAt;
    if (at == null || !_snap.recording) return 0;
    return _now().difference(at).inMilliseconds.clamp(0, 2000);
  }

  void _onEvent(RecorderEvent e) {
    switch (e) {
      case TickEvent():
        _onTick(e);
      case LapPendingEvent():
        _onLapPending(e);
      case LapEvent():
        _onLap(e);
      case PhaseEvent():
        _onPhase(e);
      case StateEvent():
        _onState(e);
      case CueEvent():
        break; // audio + haptics are the service's job (plan §3)
      // The live place between the km marks: the goal screen's panel, never the
      // card.
      case CompareEvent(kind: 'place'):
        livePlace.value = e.rank < 1 ? null : LivePlace.of(e);
      case CompareEvent():
        lastCompareAt = _now();
        lastCompare.value = e;
      case PromptEvent():
        _openPrompt(e);
      case PromptResolvedEvent():
        _closePrompt(e.id);
        // Ease off on a goal run: the runner let the goal go on purpose, so
        // the debrief never judges the finish against it.
        if (e.eased) _goal = _goal?.withEased();
        if (e.eased) livePlace.value = null;
        // A hold changes nothing; a push or ease off moves the band the voice now judges by.
        if (e.choice != 'hold') _applyTargetFactor(e.paceFactor, e.oneRep);
        if (e.eased) _dropTargetBand();
      case GoalEvent():
        lastGoal.value = e;
        try {
          moment.value = _moments.goalReached(e, eased: easedGoal);
        } catch (_) {}
      case FaultEvent():
        _onFault(e);
      case GpsProbeEvent():
        break; // the Start screen's (pre-start readiness), not the run's
      case RoutePointsEvent():
        if (!liveRoute.apply(e.fromIndex, e.latLon, e.elevM)) {
          unawaited(syncRoute());
        }
    }
    _detectMoment();
    _expirePrompt();
    notifyListeners();
  }

  void _onTick(TickEvent t) {
    _trackPause(t.state);
    _lastTickAt = _now();
    final last = _lastTickElapsedMs;
    if (last != null && t.state == RecorderState.paused && _snap.paused) {
      _lapPausedMs += (t.elapsedMs - last).clamp(0, 1 << 31);
    }
    _lastTickElapsedMs = t.elapsedMs;
    final fix = t.gpsAccuracyM != null;
    final update = (_tracker ??= engine.HrZoneTracker(
      zones: _zones(),
    )).update(t.elapsedMs, t.hr);
    final zone = update.state.zone;
    if (update.changed && _snap.runId != null) {
      unawaited(
        _zoneMemento.save(
          ZoneMemento(
            runId: _snap.runId!,
            zone: zone,
            hr: t.hr,
            elapsedMs: t.elapsedMs,
          ),
        ),
      );
    }
    // A belt has no GPS to be bad (no END REP, no GPS banner).
    final bad = !_snap.indoor && (!fix || t.gpsAccuracyM! > 20);
    final hr = t.hr;
    final prevMax = _snap.stepMaxHr;
    _snap = _snap.copyWith(
      gpsBadSinceMs: bad ? (_snap.gpsBadSinceMs ?? t.elapsedMs) : null,
      clearGpsBad: !bad,
      stepMaxHr: hr != null && (prevMax == null || hr > prevMax) ? hr : null,
    );
    _snap = _snap.copyWith(
      state: t.state,
      phase: t.phase,
      repIndex: t.repIndex,
      elapsedMs: t.elapsedMs,
      lapElapsedMs: t.lapElapsedMs,
      lapDistanceM: t.lapDistanceM,
      totalDistanceM: t.totalDistanceM,
      livePaceSecPerKm: t.lapPaceLiveSecPerKm,
      clearPace: t.lapPaceLiveSecPerKm == null,
      hr: t.hr,
      clearHr: t.hr == null,
      hrPaired: _snap.hrPaired || t.hr != null,
      gpsAccuracyM: t.gpsAccuracyM,
      clearGps: !fix,
      gpsLost: !_snap.indoor && !fix,
      hadFix: _snap.hadFix || fix,
      phaseRemainingMs: t.phaseRemainingMs,
      stepIndex: t.stepIndex,
      clearStepIndex: t.stepIndex == null,
      stepRemainingM: t.stepRemainingM,
      clearStepRemainingM: t.stepRemainingM == null,
      zone: zone,
      zonePosition: hr != null && zone > 0
          ? _zones().positionInZone(zone, hr)
          : null,
      autoPaused: t.autoPaused ?? false,
      elevGainM: t.elevGainM,
      elevLossM: t.elevLossM,
      gradePct: t.gradePct,
      clearGrade: t.gradePct == null,
      retrace: LiveRetrace(
        retracing: t.retracing ?? false,
        same: t.retraceSame ?? false,
        backToStartM: t.backToStartM,
        climbAheadM: t.climbAheadM,
        descentAheadM: t.descentAheadM,
        heightVsStartM: t.heightVsStartM,
      ),
      route: t.route,
      clearRoute: t.route == null,
      trail: t.trail,
      clearTrail: t.trail == null,
      questDoneId: t.questDoneId,
    );
  }

  /// A manual lap at the press (#26 review P1): native holds its LapEvent
  /// for up to 1 s so the distance is interpolated at the press, but a
  /// runner who sees nothing presses again. Show the new lap now: ring,
  /// "LAP n", lap clock from 0, and the phase it starts; distance and pace
  /// fill in when the LapEvent lands.
  void _onLapPending(LapPendingEvent p) {
    if (p.index < _snap.lapIndex) return; // its LapEvent already landed
    _pendingLaps[p.index] = p.endedPhase;
    _reconcile[p.index]?.cancel();
    _reconcile[p.index] = Timer(lapReconcileAfter, () {
      _reconcile.remove(p.index);
      if (_pendingLaps.remove(p.index) != null) unawaited(refreshStatus());
    });
    // The clocks read snapshot + time since the last tick; offset them so
    // the lap clock starts at 0 and a new phase's countdown starts full.
    final since = _sinceTickMs();
    _snap = _snap.copyWith(
      lapIndex: p.index + 1,
      lapElapsedMs: -since,
      lapDistanceM: 0,
    );
    final next = p.nextPhase;
    if (next != null) {
      _applyPhase(
        next,
        p.nextRepIndex ?? _snap.repIndex,
        p.nextPhaseDurationMs ?? 0,
        remainingMs: (p.nextPhaseDurationMs ?? 0) + since,
      );
    }
    lapPulse.value += 1;
  }

  void _onLap(LapEvent l) {
    _lapPausedMs = 0;
    // distanceM is cumulative run distance (RecordingSession.kt), so the
    // lap's own distance is a delta; activeMs is the lap's duration without
    // pauses and kill gaps (tMs stays wall time).
    final lapDistanceM = l.distanceM - _lastLapDistanceM;
    final lapMs = l.activeMs;
    _lastLapDistanceM = l.distanceM;
    _reconcile.remove(l.index)?.cancel();
    final shown = _pendingLaps.remove(l.index);
    final ended = shown ?? _snap.phase;
    final paces = List.of(_snap.repPaces);
    final counts = switch (_snap.mode) {
      RecordMode.intervals => ended == Phase.work,
      RecordMode.laps => true,
      RecordMode.free ||
      RecordMode.cooper ||
      RecordMode.trail ||
      RecordMode.treadmill => false,
    };
    if (counts && lapDistanceM > 0 && lapMs > 0) {
      paces.add(lapMs / 1000 / (lapDistanceM / 1000));
    }
    // G3: a goal's first lap closes the goal step (distance is cumulative
    // from Start, so it is the goal's own).
    if (_snap.isGoal && l.index == 0) {
      _snap = _snap.copyWith(goalLapMs: l.activeMs, goalLapM: l.distanceM);
    }
    if (shown != null) {
      // Already on screen since the press: fill in, no second ring.
      _snap = _snap.copyWith(repPaces: paces);
      return;
    }
    _snap = _snap.copyWith(
      lapIndex: l.index + 1,
      lapElapsedMs: 0,
      lapDistanceM: 0,
      repPaces: paces,
    );
    lapPulse.value += 1;
  }

  void _onPhase(PhaseEvent p) {
    _endOneRepTarget(p.phase);
    // Shown at the press already (LapPendingEvent): keep the running
    // countdown rather than jump it back to full.
    final shown = p.phase == _snap.phase && p.repIndex == _snap.repIndex;
    if (!shown) _applyPhase(p.phase, p.repIndex, p.phaseDurationMs);
    // Laps + remaining from the service (a manual lap mid-phase re-aligns).
    unawaited(refreshStatus());
  }

  /// A new phase, from its PhaseEvent or at the press (LapPendingEvent).
  /// [durationMs] is the phase's length; [remainingMs] the countdown as
  /// shown (at the press it is offset by the time since the last tick).
  void _applyPhase(
    Phase phase,
    int repIndex,
    int durationMs, {
    int? remainingMs,
  }) {
    final previous = _snap.phase;
    _snap = _snap.copyWith(
      phase: phase,
      repIndex: repIndex,
      phaseRemainingMs: remainingMs ?? durationMs,
      phaseDurationMs: durationMs,
      clearStepMaxHr: true,
      // The next tick carries the new step's index and metres; until then
      // currentStep is looked up by phase and rep (#28). At the press this
      // matters most: the old step's caption and metres must not linger.
      clearStepIndex: true,
      clearStepRemainingM: true,
    );
    if (previous == Phase.work &&
        (phase == Phase.recovery || phase == Phase.cooldown)) {
      repCompletePulse.value += 1;
    } else if (previous == Phase.recovery && phase == Phase.work) {
      repStartPulse.value += 1;
    }
  }

  void _clearPending() {
    for (final t in _reconcile.values) {
      t.cancel();
    }
    _reconcile.clear();
    _pendingLaps.clear();
  }

  void _onState(StateEvent s) {
    _trackPause(s.state);
    _snap = _snap.copyWith(
      state: s.state,
      runId: s.runId,
      phase: s.phase,
      // Only a paused state can be an auto-pause; the status read that
      // follows says which.
      autoPaused: s.state == RecorderState.paused ? null : false,
    );
    // Idle is final: the run is finalised, nothing left to read (and a late
    // read could still answer `finalising`).
    if (s.state != RecorderState.idle) unawaited(refreshStatus());
    if (s.state == RecorderState.idle) {
      liveRoute.clear();
      followedRoute = null;
    }
  }

  void _onFault(FaultEvent f) {
    if (_snap.indoor &&
        (f.kind == FaultKind.gpsLost || f.kind == FaultKind.gpsWeak)) {
      return;
    }
    _snap = switch (f.kind) {
      FaultKind.gpsLost => _snap.copyWith(gpsLost: true, clearGps: true),
      // Debug-only signal that a LAP reached Free mode; the screen has no LAP there.
      FaultKind.gpsWeak || FaultKind.lapIgnored => _snap,
      // Android 14 never routes volume keys to an app's session, so native
      // registers none and fires this once; the lock-screen LAP still works.
      FaultKind.volumeKeyUnavailable => _snap.copyWith(
        notice: kVolumeKeyUnavailableNote,
      ),
      // Beeps have replaced the voice (native says so once per run).
      FaultKind.voiceUnavailable => _snap.copyWith(notice: f.message),
      FaultKind.hrDisconnected => _snap.copyWith(clearHr: true),
      FaultKind.journalWriteFailed ||
      FaultKind.lowStorage ||
      FaultKind.osKilledMidRun => _snap.copyWith(fault: f.message),
      FaultKind.startFailed => _snap.copyWith(
        fault: f.message,
        discarded: true,
        state: RecorderState.idle,
      ),
    };
  }

  /// Work-rep paces from the service's lap list (cumulative `distanceM`,
  /// active-time `activeMs`). With an intervals spec, lap 0 ends the
  /// warm-up and phases then alternate, so odd indices end work reps up to
  /// the last rep (index 2·reps − 1). Without one (Laps run) every lap
  /// counts; Free runs have no laps.
  static List<double> repPacesFromLaps(
    List<LapSummary> laps,
    SessionSpec? spec,
  ) {
    if (laps.isEmpty) return const [];
    final out = <double>[];
    var prevD = 0.0;
    for (final l in laps) {
      final ms = l.activeMs;
      final m = l.distanceM - prevD;
      prevD = l.distanceM;
      final counts =
          spec == null || (l.index.isOdd && l.index <= 2 * spec.repCount);
      if (counts && ms > 0 && m > 0) out.add(ms / 1000 / (m / 1000));
    }
    return out;
  }

  /// A treadmill session's finished work reps as (prescribed distance, time):
  /// lap `2k - 1` ends work rep `k` (warm-up lap 0, then work and recovery
  /// alternate, as [repPacesFromLaps] reads it), whose step is the `k`-th work
  /// step. Reps whose step is timed carry no distance and are left out.
  static List<({double distanceM, int ms})> beltRepsFromLaps(
    List<LapSummary> laps,
    SessionSpec? spec,
  ) {
    if (spec == null || laps.isEmpty) return const [];
    final work = [
      for (final st in spec.steps)
        if (st.kind == StepKind.work) st,
    ];
    final out = <({double distanceM, int ms})>[];
    for (final l in laps) {
      if (!l.index.isOdd || l.index > 2 * work.length) continue;
      final step = work[(l.index + 1) ~/ 2 - 1];
      if (step.target != TargetKind.distance || l.activeMs <= 0) continue;
      out.add((distanceM: step.value.toDouble(), ms: l.activeMs));
    }
    return out;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _clearPending();
    lapPulse.dispose();
    prompt.dispose();
    moment.dispose();
    lastCompare.dispose();
    livePlace.dispose();
    lastGoal.dispose();
    repCompletePulse.dispose();
    repStartPulse.dispose();
    super.dispose();
  }
}

/// Native's flat `[movingMs, metres, ...]` as marks; null/odd = none.
List<engine.TreadmillMark> marksFromFlat(List<double>? flat) {
  if (flat == null || flat.length < 2) return const [];
  return [
    for (var i = 0; i + 1 < flat.length; i += 2)
      engine.TreadmillMark(flat[i].round(), flat[i + 1]),
  ];
}
