// Pigeon definitions for the Flutter <-> Kotlin channel contract (plan §2).
// Regenerate with: dart run pigeon --input pigeons/platform_api.dart
// Generated files are committed; CI fails if they drift.
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/platform_api.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/app/runsolo/platform/PlatformApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.runsolo.platform'),
    swiftOut: 'ios/Runner/PlatformApi.g.swift',
    swiftOptions: SwiftOptions(),
    dartPackageName: 'run_solo',
  ),
)
library;

import 'package:pigeon/pigeon.dart';

/// Run type picked at Start (plan §18.2, Phase 3 §3.8). Mirrors `RunMode` in
/// `package:run_engine`.
///
/// - `intervals`: the phases follow a `SessionSpec` (cues, auto-laps, manual LAP
///   overrides). Schema <= 2 `fourByFour` files map here.
/// - `laps`: by-feel laps; LAP button, notification LAP and volume keys (opt-in,
///   default on). Schema-1 `free` files map here (plan §18.7). A fartlek is
///   `laps` with the steps-empty fartlek spec.
/// - `free`: no lap input at all — no LAP button, no notification LAP action, no
///   MediaSession; `lap()` is a no-op (`FaultKind.lapIgnored` in debug builds).
/// - `cooper`: the 12-minute test with the Cooper spec: no LAP, `startReps`
///   starts the 12:00, projection cues. Not offered in the UI yet.
/// - `trail`: a `free` run on hills and dirt: no LAP, no session, and its own
///   trail-tuned auto-pause profile (`MovingDetector.forTrailAutoPause`).
enum RecordMode { intervals, laps, free, cooper, trail, treadmill }

enum Units { km, mi }

enum RecorderState { idle, recording, paused, finalising }

/// Phase of an intervals run; `none` in the other modes.
enum Phase { none, warmup, work, recovery, cooldown }

enum LapSource { button, notification, volumeKey, auto }

/// `distanceToGo`, `lastRep`, `minuteMark`, `countdown` and `projection` are
/// Phase 3 cues (I2); I1 never emits them.
enum CueKind {
  halfway,
  thirtySeconds,
  phaseEnd,
  start,
  stop,
  distanceToGo,
  lastRep,
  minuteMark,
  countdown,
  projection,
  tenSeconds,
}

enum StepKind { work, recovery }

/// `time`: value in seconds; `distance`: metres; `equalToPreviousWork`: value
/// 0, lasts as long as the work step before it took (Yasso, pyramids).
enum TargetKind { time, distance, equalToPreviousWork }

/// Work steps are always `run`; recoveries `jog`, `walk` or `stand`.
enum RecoveryStyle { run, jog, walk, stand }

enum CueProfile { standard, short, cooper }

enum FaultKind {
  gpsLost,
  gpsWeak,
  hrDisconnected,
  journalWriteFailed,
  lowStorage,

  /// The OS killed the process mid-run (read from ApplicationExitInfo on the
  /// next app open); the UI shows the OEM guidance from `exitDiagnosis`.
  osKilledMidRun,

  /// The foreground service could not start after `start` returned a run id;
  /// the run was discarded (no file). Show the message, return to Start.
  startFailed,

  /// A LAP arrived in `free` (or `cooper`) mode and was ignored. Debug builds
  /// only; a UI that shows a LAP control in that mode has a bug.
  lapIgnored,

  /// Android 14 only: volume keys never reach an app's session there, so
  /// volume-key laps are off. Fired at most once per run when volume-key laps
  /// are on; show a one-time note "use the lock-screen LAP".
  volumeKeyUnavailable,
  voiceUnavailable,
}

/// Typed errors returned by `start` (plan §2). Never a stringly-typed map.
enum StartError {
  noFinePermission,
  approximateOnly,
  locationOff,
  lowStorage,
  notificationsDenied,
  alreadyRunning,

  /// `startReplay` on a release build, or an unknown fixture name.
  replayUnavailable,

  /// `resumeRecovered` for a journal that no longer exists or is unreadable.
  noSuchJournal,

  /// The OS refused the location foreground service (Android 14+ background
  /// start, or the permission was revoked between check and start). Nothing
  /// was recorded; no run file is written.
  fgsNotAllowed,

  /// A brand-new run failed before recording began (storage, journal open);
  /// its empty journal was discarded. Try again.
  startFailed,

  /// `resumeRecovered` failed while reopening the journal. The journal is
  /// untouched and `recover()` will list it again.
  resumeFailed,

  /// The session fails validation or does not fit the mode (intervals and
  /// cooper need their session, laps takes only the fartlek, free none).
  /// Nothing started.
  unsupportedSession,
}

/// Runtime permissions the setup checklist can request (plan §10). Location is
/// the system prompt only (never a deep link); bluetooth = SCAN + CONNECT on
/// API 31+, nothing to request below.
enum PermissionKind { location, notifications, bluetooth }

/// Why the previous process died, from `ApplicationExitInfo` (API 30+).
enum ExitReason {
  /// No kill recorded for this run (normal stop, or API 29).
  none,
  osKilled,
  lowMemory,
  crash,
  userStop,
  other,
}

/// One expanded step (named `SessionStep`: a generated `Step` would clash
/// with Flutter material's `Step`). `repIndex` is 1-based; a recovery carries
/// the rep number of the work step before it (run-file JSON key `rep`).
class SessionStep {
  SessionStep({
    required this.kind,
    required this.target,
    required this.value,
    required this.style,
    required this.repIndex,
  });
  StepKind kind;
  TargetKind target;
  int value;
  RecoveryStyle style;
  int repIndex;
}

/// The expanded session (Phase 3 §3.3): Dart expands presets and custom
/// templates, Kotlin validates, journals and runs the flat step list. Written
/// to the run file as `session` (hrBand as `[low, high]`).
class SessionSpec {
  SessionSpec({
    required this.templateId,
    required this.templateVersion,
    required this.name,
    this.warmupSeconds,
    this.cooldownSeconds,
    required this.lapLockout,
    this.autoStop,
    required this.cueProfile,
    this.hrBandLow,
    this.hrBandHigh,
    required this.steps,
    this.spokenName,
  });
  String templateId;
  int templateVersion;
  String name;

  /// null = open (ends on the first LAP / `startReps`); 0 = none, step 1
  /// starts at `start()` (parkrun); otherwise fixed seconds (300..1200).
  int? warmupSeconds;

  /// null = open (runs until Stop); int = fixed seconds.
  int? cooldownSeconds;
  bool lapLockout;

  /// The recording stops itself when the last timed part ends (the last step,
  /// or a fixed cool-down): parkrun stops at 5.00 km. Null = false.
  bool? autoStop;
  CueProfile cueProfile;
  double? hrBandLow;
  double? hrBandHigh;
  List<SessionStep> steps;

  /// What the voice calls the session when it differs from the compact
  /// [name] the UI shows (goals: "30 minutes" for "30 min"); the engine fills
  /// it. Null = say [name].
  String? spokenName;
}

/// Which kind of board a run races live (Phase 4 §3.2). `distanceInTime`
/// (Phase 4 §G) ranks the most distance in a fixed time (`be:t1800`, a
/// custom time goal's `goal:t2700`); its entries carry `cooperMinuteM`.
enum LiveBoardKind { distance, intervals, cooper, distanceInTime }

/// One prior run on a live board. Exactly one of the three series is set,
/// by the board's kind: `fromStartSplitsMs` (distance: cumulative ms from
/// the Start press at each whole km, WARN-1), `liveRepPacesSecPerKm`
/// (intervals: untrimmed lap distance / lap time per work rep, null for an
/// unclean rep, BLOCK-2), `cooperMinuteM` (Cooper and distance-in-time:
/// cumulative metres at each whole minute from the Start).
class LiveEntry {
  LiveEntry({
    required this.runId,
    required this.dateMs,
    this.fromStartSplitsMs,
    this.liveRepPacesSecPerKm,
    this.cooperMinuteM,
    required this.finalMetric,
  });
  String runId;

  /// Run start, epoch millis.
  int dateMs;
  List<int>? fromStartSplitsMs;
  List<double?>? liveRepPacesSecPerKm;
  List<double>? cooperMinuteM;

  /// The board's metric for the whole run (finish ms, mean rep pace s/km,
  /// or raw Cooper VO2), for "your #k of n" at the end.
  double finalMetric;
}

/// A board the live compare ranks against: at most 20 entries (top 10 +
/// last 10, deduped). The app sends a race board with 2 or more entries; a
/// goal's board may have 1 (a second Half can still be a new best, #78).
class LiveBoard {
  LiveBoard({
    required this.key,
    required this.label,
    required this.kind,
    this.targetM,
    required this.entries,
    this.pbSplitsMs,
    this.pbSplitsLabel,
  });

  /// Distance boards: the PB's own window split at each whole km, cumulative
  /// ms from the window start (km 1 .. the board's km), dropout-bridged: the
  /// pace "chase your best" races. Null = unknown (the chase cue says nothing).
  List<int>? pbSplitsMs;

  /// Set when [pbSplitsMs] come from a NEARBY standard board, not this board's
  /// own PB (a custom 8 km goal races the 10K PB's km splits): that board's
  /// spoken name ("10K"), so the cue says "vs your 10K pace", never "best 8 km".
  String? pbSplitsLabel;

  /// The comparison key (`be:5000`, an intervals key, `cooper`, a course).
  String key;

  /// Spoken and shown name ("5K", "8 × 400 m"); the app injects any event
  /// name, the engine never writes it.
  String label;
  LiveBoardKind kind;

  /// Distance boards: the board's distance (5000 for a 5K board).
  double? targetM;
  List<LiveEntry> entries;
}

/// Phase 4 §3.4: a target to race (a predicted time or a recent PB). PD2
/// fills it; even splits over [distanceM].
class LiveTarget {
  LiveTarget({
    required this.distanceM,
    required this.targetMs,
    required this.predicted,
    this.source,
  });
  double distanceM;
  int targetMs;

  /// True = "predicted" (an estimate), false = "your PB".
  bool predicted;

  /// What a goal target was read from, "5K on 26 Oct"; null for the event or
  /// a PB. Native ignores it: the app keeps it with the run for the debrief.
  String? source;
}

/// In-run coaching nudges (Phase 4 §3.5, CR1): the engine's thresholds
/// (`NudgePlanSpec.toJson`, key for key); native compares live figures
/// against them. A null rule is off. `version` 0 = the LC1 stub (no rules).
class NudgePlan {
  NudgePlan({
    required this.version,
    this.fastStart,
    this.repFade,
    this.hrDrift,
    this.blocked,
  });
  int version;
  FastStartRule? fastStart;
  RepFadeRule? repFade;
  HrDriftRule? hrDrift;

  /// "rule:index" said on the previous run of this board (WARN-5).
  List<String>? blocked;
}

/// Fire at km 1 when the live km-1 split (ms from Start) is under [km1MaxMs].
class FastStartRule {
  FastStartRule({required this.km1MaxMs, required this.text});
  int km1MaxMs;
  String text;
}

/// At the end of rep r ≥ 3: fire when live rep r pace − rep 1 pace (s/km) is
/// over `maxDropSecPerKm[r − 1]` (null = off for that rep).
class RepFadeRule {
  RepFadeRule({required this.maxDropSecPerKm, required this.text});
  List<double?> maxDropSecPerKm;
  String text;
}

/// HR up for this pace, like with like (#56 review P2): `kmSamples[k − 1]` =
/// the recent board runs' [pace s/km, mean HR] pairs at km k. At km
/// k ≥ [firstKm]: of the runs whose pace was within [paceBand] of the live km
/// pace, with at least [minSimilar] of them, fire when the live km HR is at
/// least their median + [bpmOver].
class HrDriftRule {
  HrDriftRule({
    required this.kmSamples,
    required this.bpmOver,
    required this.paceBand,
    required this.firstKm,
    required this.minSimilar,
    required this.text,
  });
  List<List<List<double>>> kmSamples;
  double bpmOver;
  double paceBand;
  int firstKm;
  int minSimilar;
  String text;
}

/// Everything the live "you vs you" needs, built by the app at Start within
/// 150 ms or not at all (WARN-3), journaled as the `live_context` line and
/// rebuilt from it on restore (BLOCK-1). Kotlin never reads history.
class LiveContext {
  LiveContext({
    required this.boards,
    this.target,
    this.nudges,
    this.cooperCurve,
    this.cooperHistory,
    required this.coachingMuted,
    required this.builtAtMs,
    required this.engineVersion,
    this.trails,
    this.quest,
    this.coachChoice,
    this.monthFurthestM,
  });

  /// At most 3.
  List<LiveBoard> boards;
  LiveTarget? target;
  NudgePlan? nudges;

  /// Cooper: cumulative fade fractions F(1)..F(12), F(12) = 1 (§3.3).
  List<double>? cooperCurve;

  /// Cooper: past raw VO2 estimates, oldest first (the last is the previous
  /// test, for "up 2 on last time").
  List<double>? cooperHistory;
  bool coachingMuted;

  /// Epoch millis when the app built it.
  int builtAtMs;
  int engineVersion;

  /// Trails the runner has run before (at most 6), for the in-run ahead/behind
  /// and the turnaround cue on a trail they know. Null or empty = none.
  List<TrailRef>? trails;

  /// The runner's active quest, for the in-run "quest done" beat. Null = none.
  LiveQuest? quest;

  /// The pre-run choice at Start for a Free or goal run: `chase` (race your
  /// best, say how you stand) or `steady` (no comparisons). Null = the runner
  /// was not asked, so the run speaks as before. The run file records it.
  String? coachChoice;

  /// The furthest run (metres) the runner has done this calendar month so
  /// far, the base of "furthest run this month". Null = no base: that line
  /// never fires.
  double? monthFurthestM;
}

/// The active quest as the recorder needs it to say "quest done" (quests spec
/// 5.3): the app works out everything from history, Kotlin reads none.
/// `kind` is `climb_month`, `distance_month`, `trail_visits` or `climb_best`
/// (`trail_best` has no live beat and is never sent). `title` is the toast
/// ("SADDLE ×5"), `line` the spoken line. `remaining` is metres of ascent or
/// distance left, or 1 for the last trail visit. `trailId` is the known trail
/// (`TrailRef.id`) for the trail kinds; `climbStartM`/`climbEndM` (metres along
/// the trail) and `targetMs` are for `climb_best`.
class LiveQuest {
  LiveQuest({
    required this.id,
    required this.kind,
    required this.title,
    required this.line,
    this.remaining,
    this.trailId,
    this.climbStartM,
    this.climbEndM,
    this.targetMs,
  });
  String id;
  String kind;
  String title;
  String line;
  double? remaining;
  String? trailId;
  double? climbStartM;
  double? climbEndM;
  int? targetMs;
}

/// One earlier run of a known trail as a progress profile: `ms[i]` is the
/// moving time since that run's start at vertex i of the [TrailRef] geometry,
/// -1 where that run did not reach.
class TrailProfile {
  TrailProfile({required this.runId, required this.dateMs, required this.ms});
  String runId;

  /// Run start, epoch millis.
  int dateMs;
  List<int> ms;
}

/// A trail the runner has run before, handed to the recorder at Start inside
/// the live context (bounded: at most 400 vertices, never a run file).
/// `latLon` is flat `[lat, lon, ...]`; `best` and `last` are the fastest and the
/// most recent run on it (`last` null = the last run is the best);
/// `turnAlongM` is where an out-and-back trail turns round, else null.
/// `elevM` is the trail's elevation smoothed over at least 50 m (metres, one
/// value per `latLon` vertex), `elevSrc` is `baro` or `gps`, and `climbs` are
/// its climbs, in trail order: empty unless the elevation is trustworthy
/// (barometer), and null/empty when the run had no elevation at all.
class TrailRef {
  TrailRef({
    required this.id,
    required this.name,
    required this.latLon,
    required this.best,
    this.last,
    this.turnAlongM,
    this.elevM,
    this.elevSrc,
    this.climbs,
  });
  String id;
  String name;
  List<double> latLon;
  TrailProfile best;
  TrailProfile? last;
  double? turnAlongM;
  List<double>? elevM;
  String? elevSrc;
  List<TrailClimb>? climbs;
}

/// A climb on a known trail: where it starts and ends along the trail (metres
/// from the trail's start), what it gains and its average grade in percent.
class TrailClimb {
  TrailClimb({
    required this.startM,
    required this.endM,
    required this.gainM,
    required this.avgGradePct,
  });
  double startM;
  double endM;
  double gainM;
  double avgGradePct;
}

/// The known trail the run has been matched to (early in the run), and how it
/// compares with the runner's best and last run on it at the same distance along
/// the trail (like for like: not the same odometer distance). Null until a
/// trail is matched, and for a run on no known trail. `aheadBestMs` and
/// `aheadLastMs` are positive when AHEAD, negative when behind; null while
/// off the trail, in the first 100 m, or beyond where that run went.
/// `lastIsBest`: the last run is the best, so show one figure. `toTurnM` is
/// the distance to the turnaround point of an out-and-back trail; `turnCue`
/// is set from reaching it for about a minute (the screen's big "turn around";
/// the voice and the buzz fire once, natively, unless the run follows a route).
/// `elevProfile` is the trail's smoothed elevation at up to 48 evenly spaced
/// points along its whole length (`elevStepM` apart, metres above sea level as
/// recorded), `climbs` its climbs; both null when the trail has no usable
/// elevation. `toClimbM` is the distance to the start of the next climb ahead
/// (null when none is ahead or the runner is on one); `inClimb` is true while
/// on a climb.
///
/// `racing` is which run leads (`best` to start with; `last` once the runner
/// has slipped clearly behind the best and the last run is closer; back to
/// `best` on recovery). Both ahead figures are always sent.
class TrailProgress {
  TrailProgress({
    required this.trailId,
    required this.name,
    required this.alongM,
    required this.toGoM,
    required this.off,
    this.aheadBestMs,
    this.aheadLastMs,
    required this.lastIsBest,
    required this.bestDateMs,
    required this.lastDateMs,
    this.toTurnM,
    required this.turnCue,
    this.elevProfile,
    this.elevStepM,
    this.climbs,
    this.toClimbM,
    required this.inClimb,
    required this.racing,
  });
  String trailId;
  String name;
  double alongM;
  double toGoM;
  bool off;
  int? aheadBestMs;
  int? aheadLastMs;
  bool lastIsBest;
  int bestDateMs;
  int lastDateMs;
  double? toTurnM;
  bool turnCue;
  List<double>? elevProfile;
  double? elevStepM;
  List<TrailClimb>? climbs;
  double? toClimbM;
  bool inClimb;
  String racing;
}

class StartResult {
  StartResult({this.runId, this.error});
  String? runId;
  StartError? error;
}

/// One recorded lap, for a recreated UI (the "last rep" ghost survives an
/// Activity recreate). `distanceM` is the cumulative run distance at the lap.
class LapSummary {
  LapSummary({
    required this.index,
    required this.tMs,
    required this.activeMs,
    required this.distanceM,
    required this.source,
  });
  int index;

  /// Wall time since Start at the lap marker (pauses and gaps included).
  int tMs;

  /// Duration of the lap that ENDS here, excluding pauses and kill gaps —
  /// what the verdict engine's rep time will be.
  int activeMs;
  double distanceM;
  LapSource source;
}

/// Enough for a recreated UI to redraw mid-run.
class RecorderStatus {
  RecorderStatus({
    required this.state,
    this.runId,
    required this.mode,
    required this.laps,
    required this.elapsedMs,
    required this.lapIndex,
    required this.gpsFix,
    required this.hrConnected,
    required this.phase,
    required this.repIndex,
    required this.phaseRemainingMs,
    this.spec,
    this.stepIndex,
    this.stepRemainingMs,
    this.stepRemainingM,
    required this.journalOk,
    this.pausedAtElapsedMs,
    this.finishRequests,
    this.tipsMuted,
    this.prompt,
    this.autoPaused,
    this.elevGainM,
    this.elevLossM,
    this.gradePct,
    this.retracing,
    this.retraceSame,
    this.backToStartM,
    this.climbAheadM,
    this.descentAheadM,
    this.heightVsStartM,
    this.route,
    this.trail,
    this.questDoneId,
    this.goalEased,
    this.goalTargetMs,
    this.treadmillMarks,
    this.treadmillInclinePct,
  });
  RecorderState state;
  String? runId;

  /// The mode picked at Start.
  RecordMode mode;
  List<LapSummary> laps;
  int elapsedMs;
  int lapIndex;
  bool gpsFix;
  bool hrConnected;
  Phase phase;
  int repIndex;
  int phaseRemainingMs;
  SessionSpec? spec;

  /// 0-based index into `spec.steps` during work/recovery; null in warm-up,
  /// cool-down and unstructured runs.
  int? stepIndex;
  int? stepRemainingMs;

  /// Metres left in a distance step (I2; null until then).
  double? stepRemainingM;
  bool journalOk;

  /// Paused: the elapsed time the pause began at (the finish screen's end
  /// time), also after a kill and restore. Null when not paused.
  int? pausedAtElapsedMs;

  /// How many times the paused notification's "tap to finish" opened the app
  /// this run (null = none). The app opens its finish screen when this goes up;
  /// it also works on a cold start, where an event would be missed.
  int? finishRequests;

  /// Live coaching this run (LV2): null when there is none (no LiveContext,
  /// nothing to compare, or Coaching tips off in Settings), false while tips
  /// are on, true once "Mute tips" was tapped (app or notification).
  bool? tipsMuted;

  /// The mid-run coach prompt that is open right now (its [PromptEvent.timeoutMs]
  /// is what is left), so a screen that missed the event can show its buttons.
  /// Null = none.
  PromptEvent? prompt;

  /// `state == paused` and the recorder paused itself (the runner stopped,
  /// Settings -> Auto-pause), not the runner. Null/false otherwise. A manual
  /// pause on top of it makes it false.
  bool? autoPaused;

  /// Climb and descent so far (metres, barometer + GPS fused on the phone)
  /// and the grade over the last stretch (percent, + uphill). Null until
  /// the recorder has an elevation (no barometer and no altitude yet) or,
  /// for the grade, a full window of distance.
  double? elevGainM;
  double? elevLossM;
  double? gradePct;

  /// Retrace detection (the native `RetraceDetector`, one answer for the run
  /// screen and the voice check-ins). [retracing] is true while the runner is
  /// back on their own earlier track (out-and-back); [retraceSame] when they
  /// are covering it in the same direction instead of heading back. While
  /// retracing: [backToStartM] is the distance along the recorded track back
  /// to the start, [climbAheadM]/[descentAheadM] the gain/loss on the old
  /// stretch still ahead. [heightVsStartM] (+ above the start) is available
  /// whenever there is an elevation, retracing or not.
  bool? retracing;
  bool? retraceSame;
  double? backToStartM;
  double? climbAheadM;
  double? descentAheadM;
  double? heightVsStartM;

  /// Where the runner is on the followed route; null when the run follows none.
  RouteProgress? route;

  /// The known trail this run is on, with ahead/behind; null until matched.
  TrailProgress? trail;

  /// The id of the quest the run completed live (the beat fired, journaled so a
  /// restore keeps it). The screen shows its 4 s toast once per id.
  String? questDoneId;

  /// A goal run: the runner chose ease off (the coach's ease mode, rebuilt
  /// from the journal after a kill). Null on every other run.
  bool? goalEased;

  /// A goal run: the target time (ms) Start's context carried, kept in the
  /// run's journal, so a restored run still has what it raced. Null when
  /// the run has none or is not a goal run.
  int? goalTargetMs;

  /// Treadmill: the markers standing, flat `[movingMs, metres, ...]`, so a
  /// recreated screen or a restored run shows them. Null/empty = none.
  List<double>? treadmillMarks;

  /// A session (intervals, the 12-minute test) run on a treadmill: the incline
  /// in percent as sent at Start. Null = outdoors, or a free treadmill run.
  double? treadmillInclinePct;
}

/// A route to follow (Follow a route): chosen on Start from the route library,
/// simplified in Dart (at most 5,000 points), journaled as the `route` line after
/// the header and followed natively (progress, off-route alerts, turn cues), so it
/// works with the screen off. `latLon` is flat `[lat, lon, ...]` in route order;
/// `elevM` is one elevation per point, or null when the route has none.
class FollowRoute {
  FollowRoute({
    required this.id,
    required this.name,
    required this.latLon,
    this.elevM,
  });
  String id;
  String name;
  List<double> latLon;
  List<double>? elevM;
}

/// What the runner should do at the end of the followed route: [turnAround] on a
/// route that ends away from its start, [done] on a loop that closes on it.
enum RouteEndCue { turnAround, done }

/// The followed route's live figures, from the recorder's own fixes. [toGoM] is
/// the route still ahead of the runner's progress (progress only moves forward);
/// [climbToGoM] the route's ascent still ahead, null when the route has no
/// elevation. [off] is the off-route state (more than about 40 m away for about
/// 10 s, with hysteresis). [turnLabel] and [turnInM] are the next turn from the
/// route's shape ("Left turn", "Keep right", ...), null when none is ahead or
/// while off route. [endCue] is set from the moment the runner reaches the end
/// of the route until about a minute later or until they head back (it is the
/// screen's big cue; the voice and buzz fire once, natively).
class RouteProgress {
  RouteProgress({
    required this.toGoM,
    this.climbToGoM,
    required this.off,
    this.turnLabel,
    this.turnInM,
    this.endCue,
  });
  double toGoM;
  double? climbToGoM;
  bool off;
  String? turnLabel;
  double? turnInM;
  RouteEndCue? endCue;
}

/// An in-progress journal found on app open without a finalised run file.
class OrphanJournal {
  OrphanJournal({
    required this.runId,
    required this.lastLineAgeMs,
    required this.mode,
    required this.readable,
    required this.newer,
    required this.endedPaused,
    required this.elapsedMs,
  });
  String runId;
  int lastLineAgeMs;
  RecordMode mode;

  /// False when the journal has no decodable header: it can only be discarded
  /// (unless `newer`).
  bool readable;

  /// The journal was written by a newer app (schema or mode this build does not
  /// know). Unreadable here, but NEVER offered for discard: show "update the
  /// app to recover this run"; `discardJournal` refuses it (plan §18.7 W6).
  bool newer;

  /// The run was paused when the process died.
  bool endedPaused;

  /// Run time recorded before the kill (pauses and earlier gaps included).
  int elapsedMs;
}

/// Replay mode (plan §12; debug builds only): a fixture trace fed through the
/// recorder at `speed`x on a virtual clock. `fixture` is `synthetic-4x4`
/// (straight line: 60 s warmup, the spec's steps, 60 s cooldown, HR by phase)
/// or the name of a CSV under the app's Android `assets/replay/`.
class ReplayConfig {
  ReplayConfig({required this.fixture, required this.speed});
  String fixture;
  double speed;
}

/// Everything the setup checklist shows (plan §9, §10).
class PermissionStatus {
  PermissionStatus({
    required this.fineLocation,
    required this.approximateOnly,
    required this.locationEnabled,
    required this.notifications,
    required this.bluetooth,
    required this.batteryUnrestricted,
    required this.gmsAvailable,
  });
  bool fineLocation;

  /// Coarse granted without fine: recording would silently be indoor (W10).
  bool approximateOnly;
  bool locationEnabled;

  /// Granted, or not needed (API < 33).
  bool notifications;

  /// SCAN + CONNECT granted, or not needed (API < 31).
  bool bluetooth;

  /// Not under battery optimisation; false → checklist deep-links to the page.
  bool batteryUnrestricted;

  /// FusedLocationProvider available; false → raw GPS_PROVIDER fallback.
  bool gmsAvailable;
}

class BleStatus {
  BleStatus({
    required this.connected,
    this.address,
    this.name,
    this.lastHr,
    required this.adapterOn,
  });
  bool connected;
  String? address;
  String? name;
  int? lastHr;
  bool adapterOn;
}

/// Result of the OS-kill diagnosis for a run (plan §3, W11).
class ExitDiagnosis {
  ExitDiagnosis({
    required this.runId,
    required this.reason,
    required this.timestampMs,
    this.description,
    required this.manufacturer,
  });
  String runId;
  ExitReason reason;

  /// Wall-clock epoch ms of the kill, 0 when none.
  int timestampMs;

  /// Raw `ApplicationExitInfo.description`, for the diagnostics screen.
  String? description;

  /// `Build.MANUFACTURER` lower-cased, so the UI picks per-OEM guidance.
  String manufacturer;
}

class BleDevice {
  BleDevice({required this.address, this.name});
  String address;
  String? name;
}

/// What the static Auto Backup rules would back up right now (plan §4, W3):
/// `databases/runsolo.db` + `files/runs/` run files + sidecars. `files/state/`
/// is a few KB and not counted. Over the 25 MB `quotaBytes` Android backs up
/// nothing, so the app keeps the set under `budgetBytes` (15 MB) by archiving.
class BackupStatus {
  BackupStatus({
    required this.backedUpBytes,
    required this.budgetBytes,
    required this.quotaBytes,
    required this.archivedRunCount,
    required this.overBudget,
  });
  int backedUpBytes;
  int budgetBytes;
  int quotaBytes;

  /// Runs already in `files/runs-archive/` (on device, indexed, not backed up).
  int archivedRunCount;
  bool overBudget;
}

@HostApi()
abstract class RecorderApi {
  /// Idempotent: a second call while recording returns the running id. Must be
  /// called while the Activity is visible (the FGS is started from it, B2).
  ///
  /// `spec`: required for `intervals` and `cooper`, the fartlek spec or null
  /// for `laps`, null for `free`; anything else is `unsupportedSession`.
  /// `liveContext`: the history the live compare needs (Phase 4 §3.2; Kotlin
  /// does not read history), journaled as the `live_context` line after the
  /// header; null = no compare, no overlay, no nudges, nothing said. The
  /// previous Cooper VO2 for "up 2 on last time" is the last
  /// `cooperHistory` entry.
  /// `route`: a route to follow (Free, Trail and Goal runs), journaled as the
  /// `route` line; null = follow nothing.
  /// `treadmillInclinePct`: the session (intervals, `cooper`) runs on a
  /// treadmill at this incline (percent, 3 = "3 or more"): no GPS, no fix
  /// permission needed, journaled in the header. Null = outdoors. A free
  /// treadmill run is `RecordMode.treadmill` and sends null.
  StartResult start(
    RecordMode mode,
    SessionSpec? spec,
    Units units,
    LiveContext? liveContext,
    FollowRoute? route,
    double? treadmillInclinePct,
  );

  /// Debug builds only: like `start`, fed from a fixture instead of GPS/BLE.
  StartResult startReplay(
    RecordMode mode,
    SessionSpec? spec,
    Units units,
    ReplayConfig replay,
  );

  /// Continue an orphaned journal after the user confirms (plan §3): writes the
  /// `gap` line, rebuilds the step phase from the journal, restarts the FGS.
  /// Idempotent like `start`.
  StartResult resumeRecovered(String runId);
  void pause();
  void resume();
  void lap(LapSource source);

  /// The runner tapped option [optionIndex] of the open prompt [promptId]
  /// (0 = the first button). A no-op when that prompt is no longer open.
  void answerPrompt(int promptId, int optionIndex);

  /// The "Start reps" action: ends the untimed warm-up and starts rep 1 (same
  /// effect and journal line as a first `lap(button)`); a no-op anywhere else,
  /// so a manual LAP mid-rep can never be confused with starting.
  void startReps();

  /// Finalises in Kotlin (journal -> tmp -> fsync -> rename -> delete journal). No-op when idle.
  void setTreadmillDistance(double distanceM);

  /// Treadmill: the runner double-tapped the marker at [distanceM]. Native
  /// stamps the moving time, journals it and answers with every mark now
  /// standing, as flat `[movingMs, metres, movingMs, metres, ...]`. A distance
  /// not past the last mark is ignored (the standing marks come back).
  List<double> addTreadmillMark(double distanceM);

  /// Treadmill: UNDO the latest mark; answers with the marks left, same shape.
  List<double> undoTreadmillMark();

  /// Treadmill session: UNDO the latest REP DONE tap (a `lap` in a distance
  /// step), if it is still the latest thing that happened (no later lap, within
  /// a minute): the session is inside the step the tap ended, its clock
  /// unbroken. Journaled as a `lu` line. A no-op when there is nothing to undo.
  void undoRepDone();
  String? stop();
  RecorderStatus status();

  /// Called on app open: journals without a finalised file, newest first. Never
  /// includes the run that is being recorded.
  List<OrphanJournal> recover();

  /// Finalise an orphaned journal without resuming it. Returns the run file
  /// path relative to the app's files dir, or null when nothing was there.
  String? finalise(String runId);

  /// Delete an unreadable orphan (`readable == false`). Never touches a run file.
  void discardJournal(String runId);

  /// Throw the live run away (the finish screen's DISCARD): recording stops,
  /// the journal is deleted and no run file is written. False when no run is
  /// on.
  bool discardRun();
  void setCues(bool enabled);

  /// Pre-start location readiness (the Start screen): fixes with the
  /// recording's provider settings, a [GpsProbeEvent] about once a second.
  /// Idempotent. Stopped by [stopGpsProbe], by any start, and when the app
  /// leaves the foreground; foreground only, no service.
  void startGpsProbe();
  void stopGpsProbe();

  /// Start/Ready is on screen: hunt and connect the saved HR strap so GO finds
  /// it connected, for every run type. Separate from the GPS probe (a treadmill
  /// run has no probe and still wants its strap). Idempotent; the strap is let
  /// go of 5 s after nobody wants it (no run, no Start/Ready).
  void startStrapHunt();
  void stopStrapHunt();

  /// Settings → Voice → "Km splits" (default on): a Free run says each km
  /// ("3 k, 15 minutes 20, pace 5:07."). Persisted natively; applies to a run
  /// in progress too.
  void setKmSplits(bool enabled);

  /// Settings → Voice → "Spoken summary" (default on): a line as recording
  /// starts ("Trail run. Following Kastro loop, 6.2 kilometres.") and, via
  /// [speakRunSummary], one when the run is done. Persisted natively; skipped
  /// whenever voice cues are off.
  void setSpokenSummary(bool enabled);

  /// Settings → Voice → "Check-in": which metrics the km line of a Free or
  /// Trail run says besides the split, by [CheckInMetric] key in the order the
  /// runner ranks them (distance, time, pace, retrace, hrZone, heightVsStart,
  /// climb, truePace, avgPace). [zoneBottomsBpm] = the bottoms of zones 2 to 5
  /// by the runner's own HR method; null = no heart-rate line. Persisted
  /// natively and read when a run starts or resumes: a change applies from the
  /// next run, not the one in progress. A run never given one (and every
  /// replay) says the plain km split.
  void setCheckIn(List<String> metrics, List<double>? zoneBottomsBpm);

  /// Voice coaching for the next run and any run resumed after it: persisted
  /// natively, never changes a run's journal or a replay.
  void setVoiceCoach(VoiceCoachConfig config);

  /// The run's start heat slowdown (a fraction, null = none), for the live
  /// True Pace the voice coach judges: the figure the run screen's live TRUE
  /// pace uses, sent once it is fetched. Applies to the run in progress only.
  void setCoachSlowdown(double? slowdown);

  /// The end-of-run line: distance, time, average pace ([includePace] false
  /// for a 4x4 or Cooper, where a whole-run pace means nothing) and (from
  /// 20 m) the climb in [units], then [verdict] (the result screen's own words, already
  /// speakable; null when none is computed yet). Says nothing when voice cues
  /// or the spoken summary are off. Fire and forget; the audio outlives the
  /// call.
  void speakRunSummary(
    double distanceM,
    int timeMs,
    double? climbM,
    String? verdict,
    Units units,
    bool includePace,
  );

  /// Ready screen countdown voice (no recording session): warms up a speech
  /// player of its own so the first beat is not lost to TTS start-up. Dart
  /// calls it only when voice cues are on. Idempotent; starts no recorder
  /// state.
  void prepareCountdownVoice();

  /// Says one countdown beat: 3, 2, 1, or 0 for "Go". Says nothing (no tone
  /// either) when the speech engine is not ready. After the "Go" the player
  /// releases itself once idle.
  void speakCountdownBeat(int beat);

  /// The countdown was cancelled or the screen closed: stops speech, drops
  /// audio focus and releases the player.
  void stopCountdownVoice();

  /// Settings -> Run -> "Auto-pause" (default on): the recorder pauses itself
  /// when the runner stops and resumes when they move again, in Free, Laps
  /// and Goal runs (and the warm-up/cool-down of other sessions; never in a
  /// timed rep, a Cooper test or an event). Persisted natively; applies to a
  /// run in progress too.
  void setAutoPause(bool enabled);

  /// "Mute tips" in the app (LV2, A10.1): coaching off for this run only (no
  /// compare speech, no nudges; the app hides the card), the same as the
  /// notification action. A no-op when idle or already muted. Emits a
  /// [StateEvent] so the app re-reads `RecorderStatus.tipsMuted`.
  void muteTips();

  /// The user's volume-key LAP setting for Laps runs, persisted natively (the
  /// recorder reads it at start). Takes effect from the next run or resume,
  /// not the live one. Unset means on. Intervals, Free and Cooper never use
  /// volume keys, whatever this says. A no-op in effect where
  /// `PermissionsApi.volumeKeyLapsSupported()` is false.
  void setVolumeKeyLaps(bool enabled);

  /// The live run's simplified route from point [fromIndex] on, as flat
  /// `[lat, lon, lat, lon, ...]` (the live map's catch-up after the screen
  /// was recreated or a [RoutePointsEvent] was missed). Empty when idle.
  /// Read-only: recording never depends on it.
  List<double> routeSince(int fromIndex);

  /// The route the live run follows (as `start` got it, or as the journal had
  /// it after a restore), so the map can draw it under the runner's track.
  /// Null when idle or the run follows none. Read-only.
  FollowRoute? followedRoute();

  /// Run files on disk (`runs/` + `runs-archive/`) as `runId -> relative path`,
  /// for the Dart Reconciler. Journals and sidecars are not listed.
  Map<String, String> listRunFiles();

  /// Was the previous process killed by the OS while `runId` was recording?
  ExitDiagnosis exitDiagnosis(String runId);
}

/// Backup budget (plan §4). Journals live in `files/journals/`, run files in
/// `files/runs/`, overflow in `files/runs-archive/`; the rules files exclude
/// journals, the archive and the SQLite `-wal`/`-shm`/`-journal` side files.
@HostApi()
abstract class StorageApi {
  BackupStatus backupStatus();

  /// Moves the oldest run files (with their sidecars) into `runs-archive/`
  /// until the backed-up set fits the budget; returns the run ids moved. Call
  /// after each finalise/import, then run the Reconciler (rows get `repath`).
  /// Non-empty → show "export to keep older runs safe". Never touches the run
  /// being recorded, never deletes anything.
  List<String> enforceBackupBudget();
}

@HostApi()
abstract class PermissionsApi {
  PermissionStatus permissionStatus();

  /// Shows the system prompt (or the enable-location dialog for `location` when
  /// the setting is off). Resolves when the user answers; true = granted.
  @async
  bool requestPermission(PermissionKind kind);

  /// The only Settings deep link allowed (plan §10): the app's battery page.
  /// The setup checklist's battery step opens this and re-reads
  /// `batteryUnrestricted`; the direct REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
  /// dialog is not used (Play flags the declaration for this app type).
  void openBatterySettings();
  void openAppSettings();

  /// `FLAG_KEEP_SCREEN_ON` on the Activity window (design brief: screen stays
  /// on while recording, user setting). Cleared automatically when the
  /// Activity is recreated, so call it again from the recording screen.
  void setKeepScreenOn(bool enabled);

  /// Whether volume keys can land laps on this device. False on Android 14
  /// (API 34), where keys never reach an app's session: hide the volume-key
  /// LAP setting there and point at the lock-screen LAP instead.
  bool volumeKeyLapsSupported();
}

/// A place name for a run's start point, from the phone's own geocoder
/// (`android.location.Geocoder`). Run Solo sends nothing itself; the system
/// geocoder may ask Google Play services, which is said in the privacy
/// policy.
@HostApi()
abstract class PlaceApi {
  /// Where the point is: the street (the geocoder's thoroughfare, never a
  /// house number) and the area (sub-locality, else locality), e.g. "Lakeside
  /// Dr" and "Albert Park". Null when there is no geocoder on the phone, it
  /// is offline, or it has no answer: never a coordinate. Either field is
  /// null when the geocoder has no usable value for it.
  @async
  PlaceName? placeName(double lat, double lon);
}

/// What the geocoder said about one point. Both fields are display text only.
class PlaceName {
  PlaceName({this.street, this.area});
  String? street;
  String? area;
}

@HostApi()
abstract class BleApi {
  /// Scan once for Heart Rate Profile (0x180D) devices to pair (≤ 10 s).
  @async
  List<BleDevice> bleScan();

  /// Saves the address and connects; reconnects use autoConnect, never a rescan.
  void blePair(String address);
  void bleForget();
  BleStatus bleStatus();
}

// --- Events (EventChannel, <= 2 Hz to the UI) ---

sealed class RecorderEvent {}

class TickEvent extends RecorderEvent {
  TickEvent({
    required this.elapsedMs,
    required this.lapElapsedMs,
    required this.lapDistanceM,
    this.lapPaceLiveSecPerKm,
    required this.totalDistanceM,
    this.hr,
    this.gpsAccuracyM,
    required this.state,
    required this.phase,
    required this.repIndex,
    required this.phaseRemainingMs,
    this.stepIndex,
    this.stepRemainingMs,
    this.stepRemainingM,
    this.autoPaused,
    this.elevGainM,
    this.elevLossM,
    this.gradePct,
    this.retracing,
    this.retraceSame,
    this.backToStartM,
    this.climbAheadM,
    this.descentAheadM,
    this.heightVsStartM,
    this.route,
    this.trail,
    this.questDoneId,
  });

  /// Wall time since Start, pauses included.
  int elapsedMs;
  int lapElapsedMs;

  /// Distance since the last lap marker (`totalDistanceM` is cumulative).
  double lapDistanceM;

  /// Rolling 15 s "live" pace; differs from the verdict's trimmed pace.
  double? lapPaceLiveSecPerKm;
  double totalDistanceM;
  int? hr;
  double? gpsAccuracyM;
  RecorderState state;
  Phase phase;
  int repIndex;

  /// Active-time countdown of the current timed phase (0 when untimed).
  int phaseRemainingMs;

  /// As `RecorderStatus`: the 0-based step (null in warm-up/cool-down), the
  /// time left in a time step, the metres left in a distance step (whose
  /// `phaseRemainingMs` is 0).
  int? stepIndex;
  int? stepRemainingMs;
  double? stepRemainingM;

  /// As `RecorderStatus.autoPaused`.
  bool? autoPaused;

  /// As `RecorderStatus.elevGainM`, `elevLossM`, `gradePct`.
  double? elevGainM;
  double? elevLossM;
  double? gradePct;

  /// Retrace detection (the native `RetraceDetector`, one answer for the run
  /// screen and the voice check-ins). [retracing] is true while the runner is
  /// back on their own earlier track (out-and-back); [retraceSame] when they
  /// are covering it in the same direction instead of heading back. While
  /// retracing: [backToStartM] is the distance along the recorded track back
  /// to the start, [climbAheadM]/[descentAheadM] the gain/loss on the old
  /// stretch still ahead. [heightVsStartM] (+ above the start) is available
  /// whenever there is an elevation, retracing or not.
  bool? retracing;
  bool? retraceSame;
  double? backToStartM;
  double? climbAheadM;
  double? descentAheadM;
  double? heightVsStartM;

  /// As `RecorderStatus.route`.
  RouteProgress? route;

  /// As `RecorderStatus.trail`.
  TrailProgress? trail;

  /// As `RecorderStatus.questDoneId`.
  String? questDoneId;
}

class LapEvent extends RecorderEvent {
  LapEvent({
    required this.index,
    required this.tMs,
    required this.activeMs,
    required this.distanceM,
    required this.source,
  });
  int index;
  int tMs;

  /// Duration of the lap that ends here, excluding pauses and kill gaps.
  int activeMs;
  double distanceM;
  LapSource source;
}

/// A manual lap (button, notification, volume key, "Start reps") the core
/// accepted, sent at the press. The [LapEvent] with the same [index] follows
/// on the next tick (up to 1 s later, so its distance is interpolated at the
/// press); until then the UI shows the new lap from this. [endedPhase] and
/// [endedRepIndex] are the phase the lap closes, so the lap's pace is
/// attributed by the lap itself, never by arrival order. [nextPhase] is set
/// when the lap re-aligns a structured session (its [PhaseEvent] also
/// follows the [LapEvent]).
class LapPendingEvent extends RecorderEvent {
  LapPendingEvent({
    required this.index,
    required this.tMs,
    required this.activeMs,
    required this.source,
    required this.endedPhase,
    required this.endedRepIndex,
    this.nextPhase,
    this.nextRepIndex,
    this.nextPhaseDurationMs,
  });
  int index;
  int tMs;
  int activeMs;
  LapSource source;
  Phase endedPhase;
  int endedRepIndex;
  Phase? nextPhase;
  int? nextRepIndex;

  /// 0 for untimed phases, like [PhaseEvent.phaseDurationMs].
  int? nextPhaseDurationMs;
}

class CueEvent extends RecorderEvent {
  CueEvent({required this.kind, this.value});
  CueKind kind;

  /// `projection`: the projected Cooper distance in metres, or a distance
  /// step's projected finish in ms; `minuteMark`: the minute. Null otherwise.
  double? value;
}

/// A mid-run two-button coach prompt opened (decisions 22-Oct): the voice has
/// asked [text], the screen shows [options] as two big buttons, and nothing
/// answered by [timeoutMs] holds the current target. Answer with
/// `RecorderApi.answerPrompt(id, optionIndex)`; the headset answers natively
/// (one press = the first option, two = the second).
class PromptEvent extends RecorderEvent {
  PromptEvent({
    required this.id,
    required this.kind,
    required this.text,
    required this.options,
    required this.timeoutMs,
    required this.km,
    this.leadMs = 0,
  });
  int id;

  /// `last2k`, `behindTarget`, `aheadOfPb` or `betweenReps`.
  String kind;

  /// What the voice said, ending in the question ("... Push or hold?").
  String text;

  /// The two answers, first = the first button: display labels ("Push",
  /// "Hold", "Ease off").
  List<String> options;

  /// The answer window, ms: it starts when the question has been said, not
  /// when it was queued, and waits while the run is paused. In a status
  /// snapshot (a screen that missed the event) this is what is left.
  int timeoutMs;

  /// The whole km (or the rep) it fell on.
  int km;

  /// Roughly how long the question still has to be said before the window
  /// starts, ms (0 once it has). The countdown bar waits this long.
  int leadMs;
}

/// The open prompt was answered or timed out: the screen drops its buttons.
/// [choice] is `push`, `hold` or `ease`; [source] `tap`, `headset` or `timeout`.
class PromptResolvedEvent extends RecorderEvent {
  PromptResolvedEvent({
    required this.id,
    required this.choice,
    required this.source,
    this.paceFactor = 1.0,
    this.oneRep = false,
    this.eased = false,
  });
  int id;
  String choice;
  String source;

  /// The factor the voice coach now applies to the target pace (1 = none:
  /// a hold, a timeout, no target, or a push the runner was too far off for):
  /// the screen's target band follows it so screen and voice agree.
  double paceFactor;

  /// The effect lasts one rep only (a between-reps answer).
  bool oneRep;

  /// A goal run's ease off: the runner let the goal go, so the rest of the run
  /// (and its debrief) never judges the finish against the target. False for
  /// every other answer.
  bool eased;
}

/// Pre-start GPS readiness, about 1 Hz while the probe runs. The "ready"
/// threshold is the screen's; native sends the raw values.
class GpsProbeEvent extends RecorderEvent {
  GpsProbeEvent({
    required this.fix,
    this.lat,
    this.lon,
    this.accuracyM,
    this.fixAgeMs,
  });

  /// A location arrived within the last 5 s.
  bool fix;

  /// Where the runner is now (with a fresh fix only): the app picks the event
  /// course by its nearest known start. In memory only; nothing is stored
  /// until the run records.
  double? lat;
  double? lon;

  /// That fix's accuracy (m); null without a fresh fix.
  double? accuracyM;

  /// How long ago the last fix arrived; null if none yet.
  int? fixAgeMs;
}

/// New simplified route points for the live map, about 1 Hz and only while a
/// run records. [fromIndex] is the index of the first point in [latLon]
/// (flat `[lat, lon, ...]`), so Dart can append deltas and spot a gap. Points
/// come from the samples the recorder already keeps (no extra GPS request).
/// [elevM], when present, has one entry per point (same order as [latLon]
/// pairs): the barometer-smoothed elevation in metres when the phone has a
/// barometer, null per point otherwise. Null (not sent) when the recorder has
/// no elevation at all.
class RoutePointsEvent extends RecorderEvent {
  RoutePointsEvent({required this.fromIndex, required this.latLon, this.elevM});
  int fromIndex;
  List<double> latLon;
  List<double?>? elevM;
}

/// A live "you vs you" compare fired (Phase 4 §3.2, LV1), for the overlay card.
/// Sent whether or not tips are muted; [text] is the spoken phrase.
class CompareEvent extends RecorderEvent {
  CompareEvent({
    required this.boardKey,
    required this.boardLabel,
    required this.kind,
    required this.index,
    required this.rank,
    required this.of,
    this.deltaMs,
    this.deltaSecPerKm,
    this.deltaVo2,
    this.value,
    required this.text,
    required this.overlay,
  });
  String boardKey;
  String boardLabel;

  /// `distance`, `intervals`, `cooper` or `target`.
  String kind;

  /// The km, rep or minute.
  int index;

  /// This run's place among itself and [of] − 1 compared entries.
  int rank;
  int of;

  /// distance / target: live − best entry (or the target's split); negative = ahead.
  int? deltaMs;

  /// intervals: live mean rep pace − the best prior's, s/km; negative = faster.
  double? deltaSecPerKm;

  /// cooper: projected VO2 − the best past test.
  double? deltaVo2;

  /// cooper: the projected VO2; target: the target time in ms.
  double? value;
  String text;

  /// False when a recovery is under 20 s: voice only, no card.
  bool overlay;
}

/// A GOAL run reached its goal (§G): the step closed on its distance or time;
/// the recording goes on as an open cool-down. The engine's goal result from
/// the run file is the one of record; this is the live moment (the goal card).
class GoalEvent extends RecorderEvent {
  GoalEvent({
    required this.distanceGoal,
    required this.goalValue,
    required this.timeMs,
    required this.distanceM,
    required this.newBest,
    required this.interrupted,
    required this.text,
  });

  /// True for a distance goal, false for a time goal.
  bool distanceGoal;

  /// The goal: metres or seconds.
  int goalValue;

  /// Moving time at the goal point (pauses and gaps out).
  int timeMs;
  double distanceM;

  /// Beats every entry on the goal's board (never when [interrupted]).
  bool newBest;

  /// A kill gap fell before the goal (WARN-G2): the result may be off.
  bool interrupted;

  /// What was said.
  String text;
}

class FaultEvent extends RecorderEvent {
  FaultEvent({required this.kind, required this.message});
  FaultKind kind;
  String message;
}

/// Recorder state transitions (start, pause, resume, stop, finalised), so a UI
/// that missed a tick still redraws; `status()` remains the source of truth.
class StateEvent extends RecorderEvent {
  StateEvent({required this.state, this.runId, required this.phase});
  RecorderState state;
  String? runId;
  Phase phase;
}

/// Phase change (warmup -> work 1 -> recovery 1 -> ... -> cooldown).
class PhaseEvent extends RecorderEvent {
  PhaseEvent({
    required this.phase,
    required this.repIndex,
    required this.phaseDurationMs,
  });
  Phase phase;
  int repIndex;

  /// 0 for untimed phases (warmup, cooldown).
  int phaseDurationMs;
}

@EventChannelApi()
abstract class RecorderEvents {
  RecorderEvent recorderEvents();
}

// ---- Health (Send runs): Health Connect on Android, HealthKit on iOS later ----

/// Whether the phone can take a workout. `notInstalled`: Android 13 and
/// older without the Health Connect app. `needsUpdate`: it is there but too
/// old. `unsupported`: this platform has no implementation.
enum HealthAvailability { available, notInstalled, needsUpdate, unsupported }

/// What the app may write. The route is a separate permission (Health
/// Connect asks for it on its own).
class HealthStatus {
  HealthStatus({
    required this.availability,
    required this.coreGranted,
    required this.routeGranted,
  });
  HealthAvailability availability;

  /// Exercise, heart rate and distance.
  bool coreGranted;
  bool routeGranted;
}

class HealthLap {
  HealthLap({
    required this.startEpochMs,
    required this.endEpochMs,
    required this.distanceM,
  });
  int startEpochMs;
  int endEpochMs;
  double distanceM;
}

class HealthPause {
  HealthPause({required this.startEpochMs, required this.endEpochMs});
  int startEpochMs;
  int endEpochMs;
}

class HealthHrSample {
  HealthHrSample({required this.epochMs, required this.bpm});
  int epochMs;
  int bpm;
}

class HealthRoutePoint {
  HealthRoutePoint({
    required this.epochMs,
    required this.lat,
    required this.lon,
    this.altM,
    this.accuracyM,
  });
  int epochMs;
  double lat;
  double lon;
  double? altM;
  double? accuracyM;
}

/// One run as the health store takes it. Every time is epoch milliseconds;
/// Dart has already thinned the series and trimmed the route's ends.
class HealthWorkout {
  HealthWorkout({
    required this.clientRecordId,
    required this.version,
    required this.title,
    required this.startEpochMs,
    required this.endEpochMs,
    required this.utcOffsetSeconds,
    required this.distanceM,
    required this.laps,
    required this.pauses,
    required this.hr,
    required this.route,
  });

  /// The run id: writing the same run again replaces it, never duplicates.
  String clientRecordId;

  /// Rises with each write so a re-send wins over what is stored.
  int version;
  String title;
  int startEpochMs;
  int endEpochMs;

  /// The phone's offset when the run was made.
  int utcOffsetSeconds;
  double distanceM;
  List<HealthLap> laps;
  List<HealthPause> pauses;
  List<HealthHrSample> hr;
  List<HealthRoutePoint> route;
}

enum HealthWriteOutcome {
  written,
  writtenWithoutRoute,
  notAvailable,
  permissionDenied,
  failed,
}

class HealthWriteResult {
  HealthWriteResult({required this.outcome, this.detail});
  HealthWriteOutcome outcome;

  /// Short reason for `failed`; display text only.
  String? detail;
}

/// One resting heart rate reading from the health store.
class HealthRestingSample {
  HealthRestingSample({required this.epochMs, required this.bpm});
  int epochMs;
  int bpm;
}

/// [granted] false: the runner has not allowed the read (or the store is
/// not there); [samples] is then empty.
class HealthRestingRead {
  HealthRestingRead({required this.granted, required this.samples});
  bool granted;
  List<HealthRestingSample> samples;
}

/// Voice coaching for the next run (Settings → Voice → "Voice coaching" and
/// "Coaching detail"), set before start like [RecorderApi.setSpokenSummary]
/// and read natively by the recorder service, so the lines are said with the
/// screen off. [enabled] is false when voice cues or voice coaching is off.
/// [full] false = Minimal: only the next-step line ("Ten seconds, then 200
/// metres jog"); true adds target status and zone drift.
///
/// Target status needs [targetPaceSecPerKm] (a plan session's True Pace
/// estimate or a goal's pace) and says "On pace", "Ease off, 5 seconds fast"
/// or "Pick it up, 8 seconds slow" against ±[bandSecPerKm] (null = 5 s/km);
/// [slowerIsFine] for an easy run, where the pace is a ceiling. Zone drift
/// needs [plannedMaxZone] (an easy run's top zone) and [zoneBottomsBpm], the
/// bottoms of zones 2 to 5, and a strap.
class VoiceCoachConfig {
  VoiceCoachConfig({
    required this.enabled,
    required this.full,
    required this.slowerIsFine,
    this.targetPaceSecPerKm,
    this.bandSecPerKm,
    this.zoneBottomsBpm,
    this.plannedMaxZone,
    this.plannedKind,
    this.plannedMinutes,
    this.briefingTemplate,
    this.briefingFallback,
    this.plannedDistanceM,
    this.reps,
    this.sessionName,
    this.recoveryGuardrail,
    this.strainTargetHi,
  });
  bool enabled;
  bool full;
  bool slowerIsFine;
  double? targetPaceSecPerKm;
  double? bandSecPerKm;
  List<double>? zoneBottomsBpm;
  int? plannedMaxZone;

  /// The plan session being run, `easy` or `long` (null for any other run), and its
  /// planned minutes: "Halfway." and "5 minutes to go." on the run screen's clock. Not a
  /// `SessionSpec` step: the run stays a Free run.
  String? plannedKind;
  int? plannedMinutes;

  /// The start briefing (C2b A2, eng-review #1): TEMPLATES with slots ({session}, {pace}, {minutes},
  /// {distance}, {reps}) that the recorder fills on the device, in the runner's units. [briefingTemplate]
  /// is the coach's own (null until the app fetches it); [briefingFallback] is the app's own template
  /// for a plan session. Both null = the usual start line. [plannedDistanceM], [reps] and
  /// [sessionName] are what the slots speak ({pace} is [targetPaceSecPerKm], {minutes} is
  /// [plannedMinutes]). Persisted like the rest: a config saved before these reads them as null.
  String? briefingTemplate;
  String? briefingFallback;
  double? plannedDistanceM;
  int? reps;
  String? sessionName;

  /// Health Supreme's readiness brief (fresh at Start) says recovery is low or the illness watch is on, and the run
  /// is not already easy: the recorder may say ONE calm advisory line near the start. Null/false = none (and what a
  /// config from before this field reads as). Advisory only: it never changes the plan or the recording.
  bool? recoveryGuardrail;

  /// The brief's strain target ceiling (0..21), carried for later; v1 has no live strain, so nothing speaks it.
  double? strainTargetHi;
}

/// The workout write. Android: Health Connect (`androidx.health.connect`).
/// iOS: HealthKit, a later PR. The app writes finished runs; the only thing it
/// reads back is resting heart rate, after the runner taps to allow it.
@HostApi()
abstract class HealthApi {
  @async
  HealthStatus status();

  /// Ask for the core permissions (`route` false) or the route permission
  /// (`route` true). Resolves whether that group is now granted.
  @async
  bool requestAccess(bool route);

  /// Open the store page to install or update Health Connect.
  void openInstall();

  @async
  HealthWriteResult writeWorkout(HealthWorkout workout);

  /// Resting heart rate readings between the two times. Never asks for
  /// permission.
  @async
  HealthRestingRead readRestingHr(int fromEpochMs, int toEpochMs);

  /// Ask to read resting heart rate; true when allowed afterwards.
  @async
  bool requestRestingAccess();
}
