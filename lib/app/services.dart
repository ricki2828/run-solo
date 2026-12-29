/// Composition root. `AppServices.of(context)` is the only way screens reach
/// the gateways, so tests inject fakes and the APK can run on
/// `--dart-define=RUN_SOLO_FAKE=true` before the Kotlin service lands.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:run_engine/run_engine.dart' as engine;

import 'event_names.dart';
import '../map/google_map_surface.dart';
import '../map/map_surface.dart';
import '../map/topo_map_surface.dart';
import '../map/topo_maplibre.dart';
import '../platform/fake_gateway.dart';
import '../platform/gateway.dart';
import '../platform/health_gateway.dart';
import '../platform/session_strain.dart';
import '../platform/session_synthesis.dart';
import '../platform/pigeon_gateway.dart';
import '../platform/sibling_signal.dart';
import '../platform/transfer_gateway.dart';
import '../state/block_plan.dart';
import '../state/companion.dart';
import '../state/overlay_host.dart';
import '../state/courses.dart';
import '../state/progress/seen_moments_store.dart';
import '../state/quests/quest_build.dart' show kQuestsEnabled;
import '../state/quests/quest_store.dart';
import '../state/quests/quest_wire.dart';
import '../state/quests/quests_controller.dart';
import '../state/history_store.dart';
import '../state/trail_facts.dart';
import '../state/trail_ghost.dart';
import '../state/trails.dart';
import '../state/voice_warning.dart';
import '../state/live_context.dart';
import '../state/hr_zone_choice.dart';
import '../state/max_hr.dart';
import '../state/places.dart';
import '../state/route_library.dart';
import '../state/recording_controller.dart';
import '../state/intervals_icu.dart';
import '../state/load_guard.dart';
import '../state/load_history.dart';
import '../state/send_runs.dart';
import '../state/sibling_run_signals.dart';
import '../state/watch_export.dart';
import '../state/sessions.dart';
import '../state/session_strain_store.dart';
import '../state/session_synthesis_store.dart';
import '../state/settings.dart';
import '../state/target_pace.dart';
import '../state/weather.dart';
import 'quest_sync.dart';
import '../state/zone_memento.dart';
import '../topo/pack_manager.dart';
import '../topo/topo_files.dart';

const bool kFakePlatform = bool.fromEnvironment('RUN_SOLO_FAKE');

/// Where offline map packs are hosted (the bucket root holding regions.json).
/// Public Cloudflare R2 bucket; override with `--dart-define=TOPO_BASE_URL=`
/// (empty turns Offline maps off: no PackManager, no Settings row).
const String kTopoBaseUrl = String.fromEnvironment(
  'TOPO_BASE_URL',
  defaultValue: 'https://maps.taiaroa.xyz',
);

/// Start and end of a saved run (epoch ms), read without analysis use.
List<int>? _runBounds(engine.RunFile run, engine.RunAnalysis analysis) => [
  run.start.millisecondsSinceEpoch,
  run.end.millisecondsSinceEpoch,
];

class AppServices {
  AppServices({
    required this.recorder,
    required this.ble,
    required this.permissions,
    required this.settings,
    required this.history,
    required this.maps,
    required this.transfer,
    required this.storage,
    required this.health,
    SessionsController? sessions,
    CourseNamesController? courseNames,
    SeenMomentsStore? seenMoments,
    QuestStore? questStore,
    BlockPlanController? plans,
    TargetPaceController? targetPaces,
    RouteLibrary? routes,
    RecordingController? recording,
    SiblingSignal? siblingSignal,
    DateTime Function()? now,
    ZoneMementoStore? zoneMemento,
    SessionStrainStore? sessionStrain,
    SessionSynthesisStore? sessionSynthesis,
    this.weather,
    this.live,
    this.topo,
    this.companion,
    this.overlay,
    this.mediaAudio = const NoMediaAudio(),
    PlaceGateway? placeGateway,
    List<ExportTarget>? exportTargets,
    Future<Directory> Function()? tempDir,
  }) : places = PlaceResolver(
         store: history,
         gateway: placeGateway ?? FakePlaceGateway(),
       ),
       sender = SendCoordinator(
         history: history,
         settings: settings,
         targets:
             exportTargets ??
             defaultExportTargets(
               transfer,
               health,
               now: now,
               companion: companion == null
                   ? null
                   : CompanionTarget(
                       controller: companion,
                       now: now,
                       zones: () => HrZoneChoice.resolve(
                         settings.settings,
                         (now ?? DateTime.now)(),
                       ),
                     ),
             ),
         now: now,
       ),
       watch = WatchExporter(transfer: transfer, tempDir: tempDir, now: now),
       now = now ?? DateTime.now,
       siblingSignal = siblingSignal ?? SiblingSignal(app: 'run', now: now),
       sessions = sessions ?? SessionsController(MemorySessionsStore()),
       courseNames =
           courseNames ?? CourseNamesController(MemoryCourseNamesStore()),
       seenMoments = seenMoments ?? MemorySeenMomentsStore(),
       sessionStrain =
           sessionStrain ??
           SessionStrainStore(MemorySessionStrainPersistence(), now: now),
       sessionSynthesis =
           sessionSynthesis ??
           SessionSynthesisStore(MemorySessionStrainPersistence(), now: now),
       quests = QuestsController(questStore ?? MemoryQuestStore()),
       plans = plans ?? BlockPlanController(MemoryBlockPlanStore()),
       targetPaces =
           targetPaces ?? TargetPaceController(MemoryTargetPaceStore()),
       routes = routes ?? RouteLibrary(MemoryRouteStore(), now: now),
       recording =
           recording ??
           RecordingController(
             recorder,
             now: now,
             zoneMemento: zoneMemento,
             zones: () => HrZoneChoice.resolve(
               settings.settings,
               (now ?? DateTime.now)(),
             ),
           ) {
    // The companion reads the stored plan through this object, which the
    // initializer list cannot reach.
    for (final t in sender.targets) {
      if (t is CompanionTarget) {
        t.planFacts ??= planFactsFor;
        t.trailFacts ??= trailBlockFor;
        t.questFacts ??= questBlockFor;
        t.loadFacts ??= loadFactsFor;
        t.goalFacts ??= goalFactsFor;
        t.pbFacts ??= pbFor;
      }
    }
    this.sessionStrain.linkSynthesis(this.sessionSynthesis);
  }

  /// A goal run's target time and its source for the companion summary: the
  /// target the run raced, kept with it at Start (with whether an ease off let it go).
  /// A run recorded before that was kept falls back to a rebuild from the
  /// runs that came before it (never the run itself); empty for any other run
  /// or with no history.
  Future<Map<String, Object?>> goalFactsFor(RunDetail d) async {
    final kept = d.sidecar.goalTarget;
    if (kept != null) return companionGoalFactsOf(kept);
    final source = live;
    if (source == null) return const {};
    return companionGoalFacts(
      engine.goalTargetAtStart(
        d.summary.spec,
        runs: source.preparedCandidates,
        runId: d.run.id,
        start: d.run.start,
        startLocal: PlanInputs.wallClock(d.summary),
        names: kEventNames,
        hr: effortHr,
      ),
    );
  }

  /// The `pb` for a run's companion summary (`Boards.companionPb`). A run is
  /// only sent once, so when best efforts are still being built (the run just
  /// ended) wait for the background batch, at most [pbWait], rather than lose
  /// the pb for good. Only waits while this run's own efforts are unbuilt: an
  /// index entry with no run file is never built and must not hold every
  /// upload for the full wait.
  Future<({String wire, int seconds})?> pbFor(RunDetail d) async {
    var boards = await history.boards();
    final end = DateTime.now().add(pbWait);
    while (boards.pendingFor(d.run.id)) {
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) {
        companionLog('pb: boards still building, sent without');
        break;
      }
      final landed = Completer<void>();
      void ping() {
        if (!landed.isCompleted) landed.complete();
      }

      history.derivedChanged.addListener(ping);
      try {
        await landed.future.timeout(left);
      } on TimeoutException {
        companionLog('pb: boards still building, sent without');
        break;
      } finally {
        history.derivedChanged.removeListener(ping);
      }
      boards = await history.boards();
    }
    return boards.companionPb(d.run.id);
  }

  /// Longest an upload waits for best efforts to be built, for its pb.
  static const Duration pbWait = Duration(seconds: 12);

  /// `load_state` (and, for a server that takes them, `load` and
  /// `load_basis`) for a run's companion summary, from History's index rows
  /// and the same VDOT estimate Home's load warning uses.
  Future<Map<String, Object?>> loadFactsFor(
    RunDetail d, {
    required bool withLoad,
  }) async {
    var scores = const <engine.IdentityLane, engine.IdentityScore>{};
    try {
      scores = live?.identityScores() ?? scores;
    } catch (_) {}
    final all = await history.list();
    final ctx = PlanContext(
      runs: all,
      scores: scores,
      now: now(),
      maxHr: maxHr.maxHr,
    );
    return LoadWire.facts(
      all,
      d.summary,
      maxHr: maxHr.maxHr,
      vdot: ctx.vdot,
      withLoad: withLoad,
    );
  }

  /// The plan's facts for a run's companion summary: the stored block, judged
  /// against History's index rows exactly as Home shows it. Empty with no plan.
  Future<Map<String, Object?>> planFactsFor(RunDetail d) async {
    final plan = plans.plan;
    if (plan == null) return const {};
    var scores = const <engine.IdentityLane, engine.IdentityScore>{};
    try {
      scores = live?.identityScores() ?? scores;
    } catch (_) {}
    final at = now();
    final ctx = PlanContext(
      runs: await history.list(),
      scores: scores,
      now: at,
      maxHr: maxHr.maxHr,
    );
    return companionPlanFacts(
      ctx.view(
        plan,
        loadDismissed: LoadDismissal.dismissed(settings.settings, at),
      ),
      d.run.id,
      runStart: PlanInputs.wallClock(d.summary),
      paces: currentTargetPaces(),
    );
  }

  /// The quest block for a run's companion summary (`questWire`): the open
  /// offer, the active quest with its progress, the run that finished one and
  /// the one that just ended. Quests are brought up to date first, so a quest
  /// this run finished is seen as done. Null when there is nothing to say.
  Future<Map<String, Object?>?> questBlockFor(
    RunDetail d, {
    required bool names,
  }) async {
    if (!kQuestsEnabled) return null;
    final runs = await history.list();
    await syncQuests(this, runs);
    return questWire(
      quests.state,
      quests.inputsFor(runs),
      now(),
      runId: d.run.id,
      names: names,
    );
  }

  /// The trail block for a run's companion summary: the run's rank among the
  /// runs of its trail (index rows, as the boards read them) and its gap to
  /// the old best (one run file). Null off a trail or before the 3rd run.
  Future<Map<String, Object?>?> trailBlockFor(
    RunDetail d, {
    required bool names,
  }) async {
    if (d.summary.mode != RecordMode.trail) return null;
    // The run itself comes from its file when the index has no row for it yet.
    final facts = [
      for (final f in trailFactsOfAll(await history.list()))
        if (f.id != d.run.id) f,
      trailFactsOfDetail(d),
    ];
    final g = trailGroupOf(d.run.id, facts);
    if (g == null) return null;
    final asOf = trailAsOf(g, d.run.id);
    if (asOf == null || asOf.runs.length < kTrailMinRuns) return null;
    final prior = priorBestOf(asOf, d.run.id);
    final priorRun = prior == null ? null : (await history.load(prior.id))?.run;
    return trailBlock(
      runId: d.run.id,
      group: asOf,
      run: d.run,
      priorBest: priorRun,
      names: names,
      // Health data: only with the "Heart rate on cards" switch on.
      heartZones: (companion?.heartRateOn ?? false)
          ? HrZoneChoice.resolve(settings.settings, now())
          : null,
    );
  }

  final RecorderGateway recorder;
  final BleGateway ble;
  final PermissionsGateway permissions;
  final SettingsController settings;
  final RunStore history;
  final MapSurfaceFactory maps;
  final TransferGateway transfer;
  final HealthGateway health;
  final StorageGateway storage;
  final RecordingController recording;

  /// Follow a route: the routes kept on the phone.
  final RouteLibrary routes;
  final DateTime Function() now;

  /// Names a run's start point once it is finished (and lazily for old runs
  /// when their detail opens).
  final PlaceResolver places;

  /// The media volume, for Ready's "you won't hear coaching" warning; a no-op
  /// in tests and the fake APK.
  final MediaAudio mediaAudio;

  /// Send runs: the Send button and the automatic after-run sends.
  final SendCoordinator sender;

  /// Send to watch: a session as a FIT workout, a route as a GPX course.
  final WatchExporter watch;

  /// Weather per finished run (W1); null in tests and the fake APK.
  final WeatherQueue? weather;

  /// Offline map packs; null when no hosting is configured (and in most
  /// tests), which hides Settings > Offline maps.
  final PackManager? topo;

  /// The run companion; null unless the build has `COMPANION=1` (dogfood
  /// only), which hides every companion surface.
  final CompanionController? companion;

  /// The daily check-in, week strip and Health Age (Run's side of the fitness
  /// overlay); null when there is no companion. Shows nothing until the server
  /// offers it and the runner switches it on.
  final OverlayHost? overlay;

  /// The live compare's context at Start (LC1); null in tests and the fake
  /// APK. Only used when `kLiveCompare` is on (the default).
  final LiveContextSource? live;
  String? _lastFinishedRunId;

  /// Health Supreme sibling signals (start/end/edit/delete of a run). Quiet
  /// no-op without Health Supreme; never needs Telegram, Health Connect or a
  /// link to Health.
  final SiblingSignal siblingSignal;
  SiblingRunSignals? _runSignals;
  SiblingRunSignals? get runSignals => _runSignals;

  void startSiblingSignals() {
    if (_runSignals != null) return;
    _runSignals = SiblingRunSignals(
      recording: recording,
      signal: siblingSignal,
      now: now,
      runTimes: (id) async {
        final ms = await history.readRun<List<int>>(id, _runBounds);
        return ms == null
            ? null
            : (
                start: DateTime.fromMillisecondsSinceEpoch(ms[0]),
                end: DateTime.fromMillisecondsSinceEpoch(ms[1]),
              );
      },
    )..attach();
  }

  /// Delete a saved run and tell Health Supreme, with the run's original times.
  Future<void> deleteRun(RunSummary r) async {
    await history.delete(r.id);
    await forgetStrain(r.id);
    final end = r.start.add(Duration(milliseconds: r.durationMs));
    final signals = _runSignals;
    unawaited(
      signals != null
          ? signals.runDeleted(r.id, r.start, end)
          : siblingSignal.delete(r.id, r.start, end),
    );
  }

  /// Queues and drains weather: once on open (runs finished or imported
  /// while the app was closed) and whenever a recording finishes. Never
  /// during a run; failures only log.
  void startWeather() {
    final w = weather;
    if (w == null) return;
    unawaited(_weatherPass(w.reconcile));
    recording.addListener(() {
      final s = recording.snapshot;
      if (s.state != RecorderState.idle || s.runId == null) return;
      if (s.runId == _lastFinishedRunId) return;
      _lastFinishedRunId = s.runId;
      final id = s.runId!;
      // Hold first scoring before any asynchronous work can let Home or the
      // result screen freeze a verdict without its heat. Non-intervals and
      // an off weather setting have no heat-adjusted verdict to await.
      if (s.mode == RecordMode.intervals &&
          settings.settings.weatherPerRun &&
          history is FileRunStore) {
        (history as FileRunStore).holdFirstVerdictForWeather(id);
        unawaited(_weatherForNewVerdict(w, id));
      } else {
        unawaited(_weatherPass(() => w.enqueue(id)));
      }
    });
  }

  String? _lastPlacedRunId;

  /// Names each finished run's start point once, off the run's critical
  /// path (never during a run). A failure only logs; the run's detail
  /// retries when it opens.
  void startPlaces() {
    recording.addListener(() {
      final s = recording.snapshot;
      if (s.state != RecorderState.idle || s.runId == null) return;
      if (s.runId == _lastPlacedRunId) return;
      _lastPlacedRunId = s.runId;
      unawaited(places.onFinished(s.runId!, now: now()));
    });
  }

  String? _lastSentRunId;

  /// Sends each finished run to the automatic targets the runner switched on
  /// (none by default), and retries what an offline run left behind once on
  /// open. Off the run's critical path; a failure only logs.
  void startSends() {
    for (final t in sender.targets) {
      if (t is ShareFileTarget) unawaited(t.sweep());
      if (t is IntervalsIcuTarget) unawaited(t.load());
    }
    unawaited(
      _sendPass(() async {
        // Token first, or the first open after a restart finds the
        // companion off and skips it.
        await companion?.load();
        await sender.reconcile();
        if (companion != null) {
          await flushCompanionFeels(history, companion!);
          await _sendWorkPaces();
        }
      }),
    );
    recording.addListener(() {
      final s = recording.snapshot;
      if (s.state != RecorderState.idle || s.runId == null) return;
      if (s.runId == _lastSentRunId) return;
      _lastSentRunId = s.runId;
      final id = s.runId!;
      unawaited(
        _sendPass(() async {
          // Before the send reads it: a goal run's target and ease off go in the
          // sidecar first.
          await _keepGoalTarget(id);
          await sender.sendAuto(id);
          if (companion != null) {
            await _sendWorkPaces();
          }
        }),
      );
    });
  }

  Future<void> _keepGoalTarget(String id) async {
    final goal = recording.goalTargetOf(id);
    if (goal == null) return;
    try {
      await history.setGoalTarget(id, goal);
    } catch (e) {
      debugPrint('goal target: could not keep it for $id ($e)');
    }
  }

  /// Loads the strain store, then drains what Health Supreme pushed while Run
  /// was closed, and again on every resume and native poke. Failures only log.
  void startSessionStrain({SessionStrainTransport? transport}) {
    if (strainSync != null) return;
    final sync = SessionStrainSync(
      store: sessionStrain,
      transport: transport ?? ChannelSessionStrainTransport(),
      now: now,
    );
    strainSync = sync;
    unawaited(() async {
      try {
        await sessionStrain.load();
      } catch (e) {
        debugPrint('session strain: load failed ($e)');
      }
      sync.attach();
      WidgetsBinding.instance.addObserver(_ResumeDrain(sync.drain));
      await sync.drain();
    }());
  }

  /// Loads the synthesis store, then drains what Health Supreme pushed (the
  /// post-run picture, `session_synthesis_v1`), like [startSessionStrain].
  void startSessionSynthesis({SessionStrainTransport? transport}) {
    if (synthesisSync != null) return;
    final sync = SessionSynthesisSync(
      store: sessionSynthesis,
      transport: transport ?? ChannelSessionSynthesisTransport(),
      now: now,
    );
    synthesisSync = sync;
    unawaited(() async {
      try {
        await sessionSynthesis.load();
      } catch (e) {
        debugPrint('session synthesis: load failed ($e)');
      }
      sync.attach();
      WidgetsBinding.instance.addObserver(_ResumeDrain(sync.drain));
      await sync.drain();
    }());
  }

  /// A deleted run drops its strain and synthesis. Never throws.
  Future<void> forgetStrain(String runId) async {
    try {
      await sessionStrain.remove(runId);
    } catch (e) {
      debugPrint('session strain: could not drop $runId ($e)');
    }
    try {
      await sessionSynthesis.remove(runId);
    } catch (e) {
      debugPrint('session synthesis: could not drop $runId ($e)');
    }
  }

  Future<void> _sendWorkPaces() => flushCompanionWorkPaces(
    history,
    companion!,
    since: settings.settings.autoSendSince[CompanionTarget.targetId],
  );

  Future<void> _sendPass(Future<void> Function() pass) async {
    try {
      await pass();
    } catch (e) {
      debugPrint('send: pass failed ($e)');
    }
  }

  Future<void> _weatherForNewVerdict(WeatherQueue w, String id) async {
    final store = history as FileRunStore;
    try {
      if (await store.hasFrozenVerdict(id)) return;
      await w.fetchForVerdict(id).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      await store.freezeWithoutWeather(id);
      return;
    } catch (e) {
      debugPrint('weather: fetch failed for $id ($e)');
    } finally {
      store.releaseFirstVerdictForWeather(id);
    }
  }

  Future<void> _weatherPass(Future<void> Function() before) async {
    final w = weather!;
    try {
      await before();
      final r = await w.drain();
      // "Retried ... after any successful fetch" (§18.5): a success means
      // the network is back, so give the runs left behind one more go.
      if (r.ok.isNotEmpty && !r.stoppedEarly) await w.drain();
    } catch (e) {
      debugPrint('weather: pass failed ($e)');
    }
  }

  /// K1: the runner's names for event courses (`state/courses.json`).
  final CourseNamesController courseNames;

  /// Which full-screen moments were shown (`state/seen_moments.json`).
  final SeenMomentsStore seenMoments;

  /// Health Supreme's strain per run (display only; see [startSessionStrain]).
  final SessionStrainStore sessionStrain;
  SessionStrainSync? strainSync;

  /// Health Supreme's post-run synthesis per run (display only; see
  /// [startSessionSynthesis]). Linked to [sessionStrain], whose `of` follows
  /// whichever scored the run later.
  final SessionSynthesisStore sessionSynthesis;
  SessionSynthesisSync? synthesisSync;

  /// Quests and the runner's paused weeks (`state/quests.json`).
  final QuestsController quests;

  /// The 4-week progress block (`state/plan.json`), if one is running.
  final BlockPlanController plans;

  /// The paces the runner accepted from a nudge (`state/target_paces.json`).
  final TargetPaceController targetPaces;

  /// The one source of session target paces: the last prepared runs with the
  /// runner's accepted paces. Null before a prepare or with no fitness figure.
  engine.TargetPaces? currentTargetPaces() {
    try {
      final paces = live?.targetPaces(
        adopted: targetPaces.adopted,
        adoptedFrom: targetPaces.adoptedFrom,
      );
      if (paces != null) targetPaces.prune(paces);
      return paces;
    } catch (_) {
      return null;
    }
  }

  /// Saved custom Intervals templates (`state/sessions.json`, plan §3.4).
  final SessionsController sessions;

  /// The session Start would run now (A8 session card).
  engine.SessionSpec get pickedSession =>
      settings.settings.session(sessions.sessions);

  /// The engine profile from settings (plan D3 `maxHrFor` inputs).
  engine.UserProfile get profile => MaxHr.profileFor(settings.settings, now());

  /// The runner's chosen HR zones (Settings → Heart rate zones).
  engine.HrZones get hrZones => HrZoneChoice.resolve(settings.settings, now());

  MaxHrResolution get maxHr => MaxHr.resolve(settings.settings, now());

  /// The runner's HR yardsticks for the VO2 effort gate.
  engine.EffortHr get effortHr => effortHrOf(settings.settings, now());

  /// Everything in-process; used by tests and the fake APK.
  factory AppServices.fake({
    FakeRecorderGateway? recorder,
    FakeBleGateway? ble,
    FakePermissionsGateway? permissions,
    AppSettings settings = const AppSettings(),
    List<RunSummary> runs = const [],
    List<engine.RunFile> files = const [],
    Map<String, engine.RunSidecar> sidecars = const {},
    MapSurfaceFactory? maps,
    FakeTransferGateway? transfer,
    FakeHealthGateway? health,
    FakeStorageGateway? storage,
    DateTime Function()? now,
    List<CustomSession> customSessions = const [],
    Map<String, String> courseNames = const {},
    SeenMomentsStore? seenMoments,
    QuestStore? questStore,
    engine.BlockPlan? plan,
    List<engine.SavedRoute> routes = const [],
    LiveContextSource? live,
    WeatherQueue? weather,
    PackManager? topo,
    RunStore? history,
    PlaceGateway? places,
    List<ExportTarget>? exportTargets,
    CompanionController? companion,
    OverlayHost? overlay,
    TargetPaceController? targetPaces,
    SiblingSignal? siblingSignal,
  }) {
    final rec = recorder ?? FakeRecorderGateway(autoTick: true, now: now);
    final settingsCtl = SettingsController(
      MemorySettingsStore(settings),
      settings,
    );
    final clock = now ?? DateTime.now;
    final xfer = transfer ?? FakeTransferGateway();
    final fakeHealth = health ?? FakeHealthGateway();
    return AppServices(
      recorder: rec,
      ble: ble ?? FakeBleGateway(),
      permissions: permissions ?? FakePermissionsGateway(),
      settings: settingsCtl,
      history:
          history ??
          MemoryRunStore(
            runs: List.of(runs),
            files: List.of(files),
            sidecars: Map.of(sidecars),
            fake: rec,
            profile: () => MaxHr.profileFor(settingsCtl.settings, clock()),
            now: clock,
          ),
      maps: maps ?? const FakeMapSurfaceFactory(),
      transfer: xfer,
      health: fakeHealth,
      siblingSignal: siblingSignal,
      storage: storage ?? FakeStorageGateway(),
      now: now,
      sessions: SessionsController(
        MemorySessionsStore(customSessions),
        now: now,
      )..preload(customSessions),
      seenMoments: seenMoments,
      questStore: questStore,
      courseNames: CourseNamesController(MemoryCourseNamesStore(courseNames))
        ..preload(courseNames),
      plans: BlockPlanController(MemoryBlockPlanStore(plan))..preload(plan),
      targetPaces: targetPaces,
      routes: RouteLibrary(
        MemoryRouteStore(routes),
        now: now,
        offIsolate: false,
      )..preload(routes),
      live: live,
      weather: weather,
      topo: topo,
      companion: companion,
      overlay: overlay,
      placeGateway: places,
      tempDir: () async => Directory.systemTemp,
      exportTargets:
          exportTargets ??
          defaultExportTargets(
            xfer,
            fakeHealth,
            tempDir: () async => Directory.systemTemp,
            now: now,
            secrets: MemorySecretStore(),
            companion: companion == null
                ? null
                : CompanionTarget(controller: companion, now: now),
          ),
    );
  }

  static Future<AppServices> production() async {
    final support = await getApplicationSupportDirectory();
    final settings = SettingsController(
      FileSettingsStore(Directory('${support.path}/state')),
    );
    await settings.load();
    final sessions = SessionsController(
      FileSessionsStore(Directory('${support.path}/state')),
    );
    await sessions.load();
    final courseNames = CourseNamesController(
      FileCourseNamesStore(Directory('${support.path}/state')),
    );
    await courseNames.load();
    final plans = BlockPlanController(
      FileBlockPlanStore(Directory('${support.path}/state')),
    );
    await plans.load();
    final targetPaces = TargetPaceController(
      FileTargetPaceStore(Directory('${support.path}/state')),
    );
    await targetPaces.load();
    final routes = RouteLibrary(
      FileRouteStore(Directory('${support.path}/state')),
    );
    await routes.load();
    final history = FileRunStore(
      Directory('${support.path}/runs'),
      profile: () => MaxHr.profileFor(settings.settings, DateTime.now()),
    );
    PackManager? topo;
    if (kTopoBaseUrl.isNotEmpty) {
      topo = PackManager(
        root: Directory('${support.path}/topo'),
        baseUrl: Uri.parse(kTopoBaseUrl),
      );
      await topo.load();
    }
    const transfer = ShareSheetTransferGateway();
    final companion = kCompanion
        ? CompanionController(
            store: SecureSecretStore(),
            transfer: transfer,
            // Only runs that finish after "Turn on" are sent.
            onEnrolled: (now) => settings.update(
              (x) => x.withAutoSend(CompanionTarget.targetId, true, now),
            ),
          )
        : null;
    final services = AppServices(
      recorder: PigeonRecorderGateway(),
      ble: PigeonBleGateway(),
      permissions: PigeonPermissionsGateway(),
      settings: settings,
      history: history,
      maps: topo == null
          ? const GoogleMapSurfaceFactory()
          : TopoMapSurfaceFactory(
              packs: topo,
              settings: settings,
              fallback: const GoogleMapSurfaceFactory(),
              engine: MapLibreTopoEngine(TopoFiles(packsRoot: topo.root)),
            ),
      transfer: transfer,
      companion: companion,
      // Not under state/: that folder is in the Auto Backup rules, and the
      // daily answers are meant to live only on the runner's own server.
      overlay: companion == null
          ? null
          : OverlayHost(
              companion: companion,
              dataDir: Directory('${support.path}/overlay'),
              settingsOf: () => settings.settings,
            ),
      health: PigeonHealthGateway(),
      storage: PigeonStorageGateway(),
      placeGateway: PigeonPlaceGateway(),
      zoneMemento: FileZoneMementoStore(Directory('${support.path}/state')),
      sessionStrain: SessionStrainStore(
        FileSessionStrainPersistence(Directory('${support.path}/state')),
      ),
      sessionSynthesis: SessionSynthesisStore(
        FileSessionStrainPersistence(
          Directory('${support.path}/state'),
          fileName: 'session-synthesis.json',
        ),
      ),
      live: LiveContextSource(
        indexFile: history.indexFile,
        effortHr: () => effortHrOf(settings.settings, DateTime.now()),
        trailGhosts: TrailGhostSource(
          indexFile: history.indexFile,
          runDirs: [history.runsDir, history.archiveDir],
        ),
      ),
      weather: WeatherQueue(
        file: File('${support.path}/state/weather-queue.json'),
        store: history,
        provider: const OpenMeteoProvider(),
        enabled: () => settings.settings.weatherPerRun,
      ),
      topo: topo,
      sessions: sessions,
      courseNames: courseNames,
      seenMoments: FileSeenMomentsStore(Directory('${support.path}/state')),
      questStore: FileQuestStore(Directory('${support.path}/state')),
      plans: plans,
      targetPaces: targetPaces,
      routes: routes,
      mediaAudio: const ChannelMediaAudio(),
    );
    services.startSessionStrain();
    services.startSessionSynthesis();
    services.startWeather();
    services.startPlaces();
    services.startSends();
    services.startSiblingSignals();
    return services;
  }

  static AppServices of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<AppServicesScope>();
    assert(scope != null, 'No AppServicesScope above this widget');
    return scope!.services;
  }
}

class AppServicesScope extends InheritedWidget {
  const AppServicesScope({
    super.key,
    required this.services,
    required super.child,
  });

  final AppServices services;

  @override
  bool updateShouldNotify(AppServicesScope old) => old.services != services;
}

/// The effort gate's HR yardsticks: the resolved max HR and the runner's own
/// zone 4 floor. A max HR that is only the app default (no typed max, no age,
/// nothing observed) is not the runner's: no HR judgement then.
engine.EffortHr effortHrOf(AppSettings s, DateTime now) {
  final m = MaxHr.resolve(s, now);
  if (m.source == MaxHrSource.fallback) return engine.EffortHr.none;
  return engine.EffortHr(
    m.maxHr.toDouble(),
    zone4Bpm: HrZoneChoice.resolve(s, now).lowerBound(4),
  );
}

/// Drains Health Supreme's strain queue whenever the app comes back.
class _ResumeDrain with WidgetsBindingObserver {
  _ResumeDrain(this._drain);
  final Future<void> Function() _drain;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_drain());
  }
}
