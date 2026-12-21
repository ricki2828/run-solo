import 'dart:async';

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../app/routes.dart';
import '../app/quest_sync.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/block_plan.dart';
import '../state/companion.dart';
import '../state/history_store.dart';
import '../state/history_weeks.dart' show groupByWeek;
import '../state/live_context.dart';
import '../state/load_guard.dart';
import '../state/max_hr.dart';
import '../state/sessions.dart';
import '../state/settings.dart';
import '../theme/caps_text.dart';
import '../theme/ledger_tokens.dart';
import '../widgets/home_data_cards.dart';
import '../widgets/home_hero.dart';
import '../widgets/home_scores.dart' show laneUnlockApply;
import '../widgets/scroll_compress.dart';
import 'start_screen.dart' show StartArgs;
import '../widgets/week_strip.dart';
import '../widgets/chrome.dart';
import '../widgets/goal_picker.dart';
import '../state/home_progress.dart';
import '../theme/theme.dart';
import '../state/progress_snapshot.dart';
import '../widgets/home_b/home_b.dart';
import '../widgets/pace_nudge_line.dart';
import '../widgets/readiness_line.dart';
import '../widgets/load_warning.dart';
import '../widgets/recent_activity.dart';
import '../widgets/section_card.dart';
import 'companion_screen.dart';
import 'progress_screen.dart';
import 'cooper_suggest_card.dart';

/// Direction B Home: the pack hero first, then the next session, the weekly
/// streak, the four scores as lane blocks, the last-month ghost and the weekly
/// story. The reusable pieces live in `widgets/home_b/home_b.dart`.
///
/// Scores-first Home. Start opens setup with the saved session unchanged;
/// results and recent activity remain history-backed, never synthetic.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.now,
    this.onShowHistory,
    this.onShowProgress,
    this.snapshot,
    this.onOpenStory,
  });

  /// Injected for tests and goldens; defaults to [buildProgressSnapshot] over
  /// the runs Home loaded.
  final ProgressSnapshot? snapshot;

  /// Opens the weekly story screen. Until that screen lands Home shows the
  /// week's headline in a sheet.
  final void Function(WeeklyStory story)? onOpenStory;

  /// Injected for tests; defaults to the wall clock.
  final DateTime Function()? now;

  /// "All activity" switches the shell to the History tab.
  final VoidCallback? onShowHistory;

  /// Switches the shell to Progress. Standalone Home pushes Progress.
  final VoidCallback? onShowProgress;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  Future<List<RunSummary>>? _runs;
  Future<engine.HomeEstimates?>? _estimates;
  Future<String?>? _raceLine;
  Future<String?>? _trendLine;

  /// The trend line has landed once: later re-reads keep the old one shown.
  bool _trendSeen = false;
  Future<String?>? _midNote;
  Future<Map<engine.IdentityLane, engine.IdentityScore>?>? _scores;
  Future<_HomeData>? _data;
  PermissionSnapshot? _perms;
  HistoryStore? _history;
  BlockPlanController? _plans;

  /// Scroll offset for the compressing title and the hero parallax (U5).
  final ScrollCompress _scroll = ScrollCompress();
  late final ScrollController _list = _scroll.follow();

  /// The event row shows only once a course exists (A10.4, K1).
  static bool _hasEventCourse(LiveContextSource live) => live.hasEventCourse;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the app: send what the overlay queued and fetch (cheap, and
    // nothing at all while the overlay is off).
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_syncOverlay(AppServices.of(context), force: true));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final history = AppServices.of(context).history;
    if (_history != history) {
      _history?.derivedChanged.removeListener(_onDerivedChanged);
      _history = history..derivedChanged.addListener(_onDerivedChanged);
    }
    // A changed plan goes to the overlay's week strip (when it is on).
    final plans = AppServices.of(context).plans;
    if (_plans != plans) {
      _plans?.removeListener(_onPlansChanged);
      _plans = plans..addListener(_onPlansChanged);
    }
    _refresh();
  }

  @override
  void dispose() {
    _list.dispose();
    _scroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _history?.derivedChanged.removeListener(_onDerivedChanged);
    _plans?.removeListener(_onPlansChanged);
    super.dispose();
  }

  void _refresh() {
    final services = AppServices.of(context);
    _runs = services.history.list();
    _loadEstimates();
    final runs = _runs!, scores = _scores;
    final settings = services.settings.settings;
    _data = _load(
      runs,
      scores,
      midNote: _midNote,
      now: _now,
      sex: settings.profileSex,
      birthYear: settings.birthYear,
      hr: services.effortHr,
      quests: runs.then((r) => syncQuests(services, r)),
    );
    services.permissions.status().then((p) {
      if (mounted) setState(() => _perms = p);
    });
    unawaited(_syncOverlay(services));
    // The coach's next session, quietly: nothing shows if it fails.
    final companion = services.companion;
    if (companion != null) {
      companion.load().then((_) async {
        await companion.refreshNext();
        // The coach's start briefing for the next session, cached for Start (which never fetches).
        await companion.refreshBriefing();
      });
    }
  }

  /// Never throws: a failed scores read comes back as [_HomeData.failed],
  /// so Home still shows Start and the run list.
  static Future<_HomeData> _load(
    Future<List<RunSummary>> runs,
    Future<Map<engine.IdentityLane, engine.IdentityScore>?>? scores, {
    Future<String?>? midNote,
    required DateTime now,
    required ProfileSex sex,
    required int? birthYear,
    required engine.EffortHr hr,
    required Future<QuestSync> quests,
  }) async {
    final r = await runs;
    final sc = scores == null
        ? const <engine.IdentityLane, engine.IdentityScore>{}
        : await scores;
    final q = await quests;
    final note = midNote == null ? null : await midNote;
    final snap = buildProgressSnapshot(
      r,
      now: now,
      sex: sex,
      birthYear: birthYear,
      hr: hr,
      pausedWeeks: q.pausedWeeks,
    );
    return sc == null
        ? _HomeData(r, const {}, snap, failed: true, localPaused: q.localPaused)
        : _HomeData(r, sc, snap, localPaused: q.localPaused, midNote: note);
  }

  void _loadEstimates() {
    // PD2: ESTIMATED TIMES and the fitness hero read the index's derived
    // data, prepared off the UI isolate; both show once the first prepare
    // lands.
    final live = AppServices.of(context).live;
    if (live != null) {
      // Distances in a "didn't count" line follow the runner's units.
      final units = AppServices.of(context).settings.settings.units == Units.mi
          ? engine.Units.mi
          : engine.Units.km;
      _estimates = live.prepare().then(
        (_) => live.homeEstimates(
          includeEvent: _hasEventCourse(live),
          units: units,
        ),
      );
      // A failed read just means the generic hint stays.
      _midNote = live
          .prepare()
          .then<String?>((_) => live.effortNote(units: units)?.line)
          .catchError((_) => null);
      _raceLine = live
          .prepare()
          .then<String?>((_) => live.raceEstimates()?.homeLine)
          .catchError((_) => null);
      _trendLine = live
          .prepare()
          .then<String?>((_) => live.vo2TrendLine())
          .catchError((_) => null)
          // Runs before any builder sees the result.
          .then<String?>((line) {
            _trendSeen = true;
            return line;
          });
      // A failed read becomes null here, so no error is left unhandled.
      _scores = live
          .prepare()
          .then<Map<engine.IdentityLane, engine.IdentityScore>?>(
            (_) => live.identityScores(),
          )
          .catchError((_) => null);
    } else {
      _scores = null;
      _midNote = null;
    }
  }

  /// #72 review P3: a just-finished run's derived data lands a moment after
  /// the first prepare, so the card lagged one background batch. Re-run the
  /// estimates chain when the batch lands; prepare() re-reads the index only
  /// when it changed, so a no-op batch costs one stat.
  ///
  /// 29-Sep field test: reload EVERYTHING, RECENT ACTIVITY included - the
  /// finish flow pops back here without re-running [_refresh], so the new
  /// run only showed after an app restart.
  /// "Pause this week" / "Undo pause": stored on the device, then Home and its
  /// streak are rebuilt from the same runs.
  Future<void> _setPause(int weeksBack, {required bool paused}) async {
    final services = AppServices.of(context);
    final week = engine.ProgressMath.weekIndex(_now) - weeksBack;
    if (paused) {
      await services.quests.pauseWeek(week);
    } else {
      await services.quests.unpauseWeek(week);
    }
    if (mounted) setState(_refresh);
  }

  void _onDerivedChanged() {
    if (!mounted) return;
    setState(_refresh);
  }

  /// Start and Change both open setup; with a session to preset, setup opens
  /// preset to it (setup keeps it only if a run starts).
  Future<void> _start(
    AppSettings Function(AppSettings)? apply, {
    bool ready = false,
  }) async {
    final perms = _perms;
    final settings = AppServices.of(context).settings.settings;
    final picked = apply?.call(settings) ?? settings;
    if (ready &&
        picked.recordMode != RecordMode.treadmill &&
        perms != null &&
        !perms.canRecord) {
      final ok = await Navigator.of(context).pushNamed(Routes.permissions);
      if (!mounted || ok != true) {
        _refresh();
        return;
      }
    }
    if (!mounted) return;
    // The session button goes to Ready (the one START); Change and the
    // score tiles open the picker.
    await Navigator.of(context).pushNamed(
      Routes.start,
      arguments: ready ? StartArgs(preset: apply, readyFirst: true) : apply,
    );
    if (mounted) setState(_refresh);
  }

  static String _capitalised(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// What Start would run from the saved choice, before any recommendation.
  static String _lastUsedName(AppSettings s, engine.SessionSpec picked) {
    if (s.goalRun) {
      final label = goalLabel(s);
      return label == 'Distance or time' ? 'goal run' : label;
    }
    return switch (s.lastMode) {
      RecordMode.treadmill => 'TREADMILL',
      RecordMode.free => 'free run',
      RecordMode.trail => 'trail run',
      RecordMode.laps =>
        picked.templateId == engine.SessionSpec.broncoId
            ? 'Bronco test'
            : 'laps run',
      RecordMode.cooper => '12-minute test',
      RecordMode.intervals => picked.name,
    };
  }

  void _openStory(WeeklyStory story) {
    final open = widget.onOpenStory;
    if (open != null) return open(story);
    Navigator.of(context).pushNamed(Routes.weeklyStory, arguments: story);
  }

  void _openProgress() {
    if (widget.onShowProgress != null) {
      widget.onShowProgress!();
    } else {
      Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => const ProgressScreen()));
    }
  }

  Future<void> _openPlan() async {
    await Navigator.of(context).pushNamed(Routes.plan);
    if (mounted) setState(_refresh);
  }

  void _onPlansChanged() {
    if (mounted) unawaited(_syncOverlay(AppServices.of(context), force: true));
  }

  /// The overlay's Home sync: send what is queued, fetch, then feed the
  /// server the plan and the VO2 estimate. Quiet: a failure shows nothing.
  Future<void> _syncOverlay(AppServices services, {bool force = false}) async {
    final host = services.overlay;
    if (host == null) return;
    try {
      await services.companion?.load();
      await host.load();
      await services.companion?.refreshNext();
      final data = await _data;
      if (!mounted) return;
      engine.BlockView? view;
      if (data != null && !data.failed) {
        final settings = services.settings.settings;
        view =
            PlanContext(
              runs: data.runs,
              scores: data.scores,
              now: _now,
              maxHr: services.maxHr.maxHr,
            ).view(
              services.plans.plan,
              loadDismissed: LoadDismissal.dismissed(settings, _now),
            );
      }
      // No data (or a failed read) with a plan on file is not "no plan":
      // leave the server's week as it is.
      final planKnown =
          services.plans.plan == null || (data != null && !data.failed);
      await host.onHome(
        planKnown: planKnown,
        plan: view,
        hero: services.live?.vo2Hero(),
        force: force,
      );
    } catch (e) {
      debugPrint('overlay: home sync failed (${e.runtimeType})');
    }
  }

  void _openRun(RunSummary r) {
    Navigator.of(context).pushNamed(
      r.isFourByFour ? Routes.verdict : Routes.runDetail,
      arguments: r.id,
    );
  }

  /// As the lane blocks below spell it.
  static String _laneName(engine.IdentityLane l) => l.name.toUpperCase();

  /// The hero's pages, each only when it has something real: the next
  /// session (always) and the last run, then up to three of: the last 7
  /// days, the VO2 trend, this week's zone 2, with the lanes summary and the
  /// race estimates filling spare slots ([heroSlots]).
  List<HeroPage> _heroPages({
    required String nextTitle,
    required bool planned,
    required engine.SessionSpec? nextSpec,
    required _HomeData? data,
    required engine.HomeEstimates? estimates,
    required AppSettings settings,
    required int? age,
    engine.IdentityLane? better,
    required engine.LoadCheck? load,
    required bool warned,
    required String? trendLine,
  }) {
    RunSummary? last;
    for (final r in data?.runs ?? const <RunSummary>[]) {
      if (r.missing) continue;
      if (last == null || r.start.isAfter(last.start)) last = r;
    }
    final lanes = data == null || data.failed
        ? null
        : _lanePage(data.scores, settings.profileSex, age, better);
    final times = estimates?.rows ?? const <engine.HomeEstimateRow>[];
    final ready = data != null && !data.failed;
    // The VO2 line lands after the first frame: hold its slot until then.
    final trendPending = _trendLine != null && !_trendSeen;
    final lead = [
      HeroPage(
        id: 'next',
        kicker: planned ? 'NEXT SESSION · PLAN' : 'NEXT SESSION',
        title: _capitalised(nextTitle),
        chip: _voiceChip(settings),
        lines: _sessionLines(_capitalised(nextTitle), nextSpec),
      ),
      if (last case final run?)
        HeroPage(
          id: 'last',
          kicker: 'LAST RUN · ${Fmt.dayDate(run.localStart).toUpperCase()}',
          // A run with no distance (some treadmill runs) leads with time.
          title: run.distanceM > 0
              ? Fmt.distance(run.distanceM, settings.units)
              : Fmt.clock(run.durationMs),
          lines: [if (run.distanceM > 0) Fmt.clock(run.durationMs)],
          onTap: () => _openRun(run),
        ),
    ];
    final race = times.isEmpty
        ? null
        : HeroPage(
            id: 'race',
            kicker: 'RACE ESTIMATE',
            title: '${times.first.label} ${times.first.time}',
            lines: [
              for (final r in times.skip(1).take(2)) '${r.label} ${r.time}',
              ...?estimates?.sourceLines.take(1),
            ],
            onTap: _openProgress,
          );
    // Until the runs are read nobody knows which slots are spare.
    if (data == null) return lead;
    return heroSlots(
      lead: lead,
      insights: [
        // The warning card already says it, and louder.
        if (ready && !warned) _weekPage(load, settings.units),
        _trendPage(trendLine),
        if (ready) _zonePage(data),
      ],
      fill: [lanes, race],
      held: trendPending ? 1 : 0,
    );
  }

  /// What the voice will do on the next run, from Settings → Voice.
  static String _voiceChip(AppSettings s) => !s.cues
      ? 'VOICE: OFF'
      : s.voiceCoaching
      ? 'VOICE: COACH'
      : 'VOICE: CUES';

  /// The next session's shape and rough length, for a session with work reps
  /// only: a free or goal run has neither. The picker's own words and
  /// estimate, so the two never disagree.
  static List<String> _sessionLines(String title, engine.SessionSpec? spec) {
    if (spec == null || spec.workSteps.isEmpty) return const [];
    var shape = SessionText.structure(spec);
    // The title often is the first half already ("8 × 400 m").
    if (shape.startsWith('$title · ')) {
      shape = shape.substring(title.length + 3);
    }
    return [
      if (shape != title) shape,
      'About ${SessionText.estimateMinutes(spec)} min in total',
    ];
  }

  /// Distance in the last 7 days against the usual week: the load check's own
  /// figures, so it needs the same history.
  HeroPage? _weekPage(engine.LoadCheck? load, Units units) {
    final km = load?.acuteKm;
    final ratio = load?.distanceRatio;
    if (km == null || ratio == null || km <= 0) return null;
    return HeroPage(
      id: 'week',
      kicker: 'LAST 7 DAYS',
      title: Fmt.distance1(km * 1000, units),
      lines: [_vsUsual(ratio)],
      onTap: widget.onShowHistory,
    );
  }

  static String _vsUsual(double ratio) {
    final percent = ((ratio - 1) * 100).round();
    if (percent == 0) return 'About your usual week.';
    if (percent < 0) return '${-percent}% less than your usual week.';
    final more = engine.loadVsUsualPhrase(
      ratio,
      'your usual week',
      'your usual week',
    );
    return '${_capitalised(more)}.';
  }

  HeroPage? _trendPage(String? line) {
    final hero = AppServices.of(context).live?.vo2Hero();
    if (line == null || hero == null) return null;
    return HeroPage(
      id: 'vo2',
      kicker: 'VO2 TREND',
      title: 'VO2 ${hero.vo2.toStringAsFixed(1)}',
      // The figure may be months old: say where it came from.
      lines: [line, 'From your ${hero.carriedFrom(_now)}.'],
      onTap: _openProgress,
    );
  }

  /// This calendar week's heart-rate samples, as the week strip counts them.
  /// Zones from a made-up max HR are not the runner's, so no page then.
  HeroPage? _zonePage(_HomeData data) {
    final services = AppServices.of(context);
    if (services.maxHr.source == MaxHrSource.fallback) return null;
    final days = WeekStrip.daysOf(data.runs, services.hrZones, _now);
    var zone2 = 0.0, all = 0.0;
    for (final day in days) {
      zone2 += day[2];
      for (var z = 1; z <= 5; z++) {
        all += day[z];
      }
    }
    // "0 min" is no insight: the slot goes to a page that says something.
    if (all <= 0 || (zone2 / 60).round() == 0) return null;
    return HeroPage(
      id: 'zone2',
      kicker: 'THIS WEEK',
      title: '${(zone2 / 60).round()} min',
      // The streak is on the chip above the hero.
      lines: const ['In heart-rate zone 2.'],
      onTap: _openProgress,
    );
  }

  /// Strongest, weakest and what unlocks next; the four blocks stay below.
  /// Without an age band there is nothing to rank, so no page.
  HeroPage? _lanePage(
    Map<engine.IdentityLane, engine.IdentityScore> scores,
    ProfileSex sex,
    int? age,
    engine.IdentityLane? better,
  ) {
    final ranked = <(engine.IdentityLane, int)>[];
    // The lane "How to get better" is about, when it is still locked: the
    // two must not name different next unlocks.
    engine.IdentityLane? locked = better != null && scores[better] == null
        ? better
        : null;
    for (final lane in engine.IdentityLane.values) {
      final s = scores[lane];
      if (s == null) {
        locked ??= lane;
        continue;
      }
      final p = ScoreNorms.percentile(
        lane,
        s.vdot,
        s.source,
        sex: sex,
        age: age,
      );
      if (p != null) ranked.add((lane, p));
    }
    if (ranked.isEmpty) return null;
    ranked.sort((a, b) => b.$2.compareTo(a.$2));
    final best = ranked.first;
    final worst = ranked.last;
    return HeroPage(
      id: 'lanes',
      kicker: 'YOUR STRONGEST LANE',
      title: '${_laneName(best.$1)} ${best.$2}',
      lines: [
        'Percentile of your age band.',
        if (ranked.length > 1) 'Weakest: ${_laneName(worst.$1)} ${worst.$2}',
        // As on the blocks below: an old score says so.
        for (final lane in {best.$1, worst.$1})
          if (scores[lane]!.stale)
            '${_laneName(lane)} is ±${scores[lane]!.uncertaintyPct}% '
                'as of ${Fmt.dayMonth(scores[lane]!.date)}',
        if (locked != null)
          'Unlock ${_laneName(locked)}: ${HomeLaneBlocks.setBy[locked]}',
      ],
      onTap: _openProgress,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final text = Theme.of(context).textTheme;
    final services = AppServices.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        services.settings,
        services.plans,
        services.targetPaces,
      ]),
      builder: (context, _) {
        final settings = services.settings.settings;
        final perms = _perms;
        return Scaffold(
          appBar: RunAppBar(
            title: 'RUN SUPREME',
            showBack: false,
            compress: _scroll,
            trailing: FutureBuilder<_HomeData>(
              future: _data,
              builder: (context, snap) {
                final data = snap.data;
                final view = data == null || data.failed
                    ? null
                    : PlanContext(
                        runs: data.runs,
                        scores: data.scores,
                        now: _now,
                        maxHr: services.maxHr.maxHr,
                      ).view(
                        services.plans.plan,
                        loadDismissed: LoadDismissal.dismissed(settings, _now),
                      );
                return Text(
                  view == null ? Fmt.dayDate(_now) : PlanText.barLine(view),
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                );
              },
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              controller: _list,
              padding: const EdgeInsets.symmetric(
                horizontal: Space.screenGutter,
              ),
              child: Column(
                children: [
                  const SizedBox(height: Space.x16),
                  FutureBuilder<_HomeData>(
                    future: _data,
                    builder: (context, snap) {
                      final data = snap.data;
                      final age = settings.birthYear == null
                          ? null
                          : _now.year - settings.birthYear!;
                      final rec = data == null || data.failed
                          ? null
                          : Recommendation.of(
                              data.scores,
                              data.runs,
                              now: _now,
                              sex: settings.profileSex,
                              age: age,
                              presetEdits: settings.allPresetEdits,
                              midNote: data.midNote,
                            );
                      // The running plan, if any: judged from History's index
                      // rows and the same scores as the hero.
                      final planCtx = data == null
                          ? null
                          : PlanContext(
                              runs: data.runs,
                              scores: data.scores,
                              now: _now,
                              maxHr: services.maxHr.maxHr,
                            );
                      final planView = planCtx?.view(
                        services.plans.plan,
                        loadDismissed: LoadDismissal.dismissed(settings, _now),
                      );
                      final next = planView?.finished == false
                          ? planView!.next
                          : null;
                      final warned =
                          planCtx?.loadCheck.flag != null &&
                          !LoadDismissal.dismissed(settings, _now);
                      // While the warning says an easy run is the safer
                      // choice, Start is the easy run; the planned hard
                      // session stays one tap away. A plan already eases its
                      // own next session, and a free run is already easy.
                      final hardPick =
                          next == null &&
                          warned &&
                          (rec == null
                              ? settings.lastMode != RecordMode.free &&
                                    settings.lastMode != RecordMode.trail
                              : rec.lane != engine.IdentityLane.long);
                      final plannedApply = next == null
                          ? rec?.apply
                          : PlanStart.apply(next.session);
                      final plannedName =
                          rec?.sessionName ??
                          _lastUsedName(settings, services.pickedSession);
                      // What Start would set up, for the hero's description.
                      // Start and Change never wait on the scores: until they
                      // load (or if they fail) it is the last run type.
                      final startApply = hardPick
                          ? PlanStart.easyRun
                          : plannedApply;
                      final startSettings =
                          startApply?.call(settings) ?? settings;
                      final nextSpec =
                          startSettings.recordMode == RecordMode.intervals &&
                              !startSettings.goalRun
                          ? startSettings.session(services.sessions.sessions)
                          : null;
                      // What the next session is called.
                      final nextName = hardPick
                          ? 'Easy run'
                          : next?.session.name ?? plannedName;
                      final snap0 =
                          widget.snapshot ??
                          data?.snapshot ??
                          ProgressSnapshot.empty;
                      final firstRun = data == null || data.runs.isEmpty
                          ? null
                          : data.runs
                                .map((r) => r.start)
                                .reduce((a, b) => a.isBefore(b) ? a : b);
                      final weekN = firstRun == null
                          ? 1
                          : _now.difference(firstRun).inDays ~/ 7 + 1;
                      // No name is held in the app, so no greeting: the chip
                      // sits alone on the right.
                      return Column(
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: BlockChip(
                              key: const ValueKey('home-week-chip'),
                              label: snap0.streak.weeks >= 2
                                  ? '${snap0.streak.weeks} WK STREAK'
                                  : 'WEEK $weekN',
                              fill: t.inkPrimary,
                              ink: t.bgBase,
                            ),
                          ),
                          const SizedBox(height: Space.x8),
                          FutureBuilder<engine.HomeEstimates?>(
                            future: _estimates,
                            builder: (context, estimates) =>
                                FutureBuilder<String?>(
                                  future: _trendLine,
                                  builder: (context, trend) => HomeHero(
                                    scroll: _scroll,
                                    pages: _heroPages(
                                      load: planCtx?.loadCheck,
                                      warned: warned,
                                      trendLine: trend.data,
                                      nextTitle: nextName,
                                      planned: next != null,
                                      nextSpec: nextSpec,
                                      data: data,
                                      estimates: estimates.data,
                                      settings: settings,
                                      age: age,
                                      better: rec?.lane,
                                    ),
                                    footer: (page) => _HeroFooter(
                                      // Why the next session is an easy run,
                                      // beside Start; the full warning is in
                                      // the card below.
                                      why: hardPick
                                          ? 'Easy today: this week is well above '
                                                'your usual.'
                                          : null,
                                      // The next page's title names the
                                      // session; elsewhere only Start can.
                                      startLabel: page.id == 'next'
                                          ? 'Start ›'
                                          : '${_capitalised(nextName)} ›',
                                      onStart: () =>
                                          _start(startApply, ready: true),
                                      onChange: () => _start(null),
                                    ),
                                  ),
                                ),
                          ),
                          // The daily check-in (about yesterday) and the week
                          // strip sit above the coach's card; nothing at all
                          // unless the overlay is on (opt-in, owner-only).
                          if (services.overlay != null) ...[
                            OverlayHomeSlot(
                              host: services.overlay!,
                              part: OverlayPart.checkin,
                            ),
                            OverlayHomeSlot(
                              host: services.overlay!,
                              part: OverlayPart.week,
                            ),
                          ],
                          // Coach "next session" sits right under the hero
                          // (UI review finding 11); empty when there is none.
                          if (services.companion != null)
                            ListenableBuilder(
                              listenable: services.companion!,
                              builder: (context, _) => _CoachSlot(
                                controller: services.companion!,
                                now: _now,
                              ),
                            ),
                          if (services.overlay != null)
                            OverlayHomeSlot(
                              host: services.overlay!,
                              part: OverlayPart.health,
                            ),
                          const SizedBox(height: Space.x16),
                          _GetBetter(
                            warning: warned
                                ? LoadWarning(
                                    flag: planCtx!.loadCheck.flag!,
                                    now: _now,
                                  )
                                : null,
                            summary: next == null || planView == null
                                ? null
                                : PlanText.homeLine(planView, _now),
                            reason: next?.session.reason ?? rec?.reason,
                            target: next == null
                                ? null
                                : PlanText.targetLine(
                                    next.session,
                                    planCtx?.vdot,
                                    settings.units,
                                    paces: services.currentTargetPaces(),
                                  ),
                            anywayLabel: hardPick
                                ? 'Do the $plannedName anyway'
                                : null,
                            onAnyway: () => _start(plannedApply, ready: true),
                            planLabel: planView == null
                                ? (data == null || data.failed
                                      ? null
                                      : 'Build a 4-week plan around your scores')
                                : planView.finished
                                ? 'Plan done: ${planView.doneCount} of '
                                      '${planView.totalCount}. Build the next 4 weeks'
                                : 'See the plan',
                            onPlan: _openPlan,
                          ),
                          const SizedBox(height: Space.x16),
                          // Where you sit in your age band: a card now, the
                          // screen's one pastel is the hero above.
                          PackHero(
                            compact: MediaQuery.sizeOf(context).height < 720,
                            level: snap0.level,
                            pack: snap0.pack,
                            runCount: snap0.runCount,
                            noNorms:
                                settings.profileSex == ProfileSex.preferNot,
                            needsBirthYear: settings.birthYear == null,
                            needsProfile:
                                settings.profileSex == ProfileSex.notSet ||
                                settings.birthYear == null,
                            onAddProfile: () =>
                                Navigator.of(context)
                                    .pushNamed(Routes.settings),
                          ),
                          const SizedBox(height: Space.x16),
                          StreakCard(
                            streak: snap0.streak,
                            firstsDone: snap0.firstsDone,
                            firstsTotal: kFirstsTotal,
                            now: _now,
                            undoable: {
                              for (final b in const [0, 1])
                                if (data?.localPaused.contains(
                                      engine.ProgressMath.weekIndex(_now) - b,
                                    ) ??
                                    false)
                                  b,
                            },
                            onPause: (back) => _setPause(back, paused: true),
                            onUndoPause: (back) =>
                                _setPause(back, paused: false),
                          ),
                          const SizedBox(height: Space.x16),
                          if (data == null || data.failed) ...[
                            Text(
                              data == null
                                  ? ProgressHeadline.loading.line
                                  : ProgressHeadline.failed.line,
                              style: RunSoloType.body15.copyWith(
                                color: t.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: Space.x16),
                          ],
                          if (data != null && !data.failed) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: Space.x8),
                              child: Text(
                                data.scores.isEmpty
                                    ? 'SET YOUR SCORES'
                                    : 'YOUR FOUR SCORES',
                                style: RunSoloType.micro11.copyWith(
                                  color: t.inkSecondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            HomeLaneBlocks(
                              scores: data.scores,
                              profileSex: settings.profileSex,
                              age: age,
                              onOpen: _openProgress,
                              onUnlock: _start,
                            ),
                            const SizedBox(height: Space.x16),
                          ],
                          if (snap0.ghost != null) ...[
                            GhostCard(ghost: snap0.ghost!),
                            const SizedBox(height: Space.x16),
                          ],
                          if (snap0.story != null) ...[
                            StoryButton(
                              story: snap0.story!,
                              units: settings.units,
                              onTap: () => _openStory(snap0.story!),
                            ),
                            const SizedBox(height: Space.x16),
                          ],
                          if (data != null) ...[
                            // An empty week is one line, not a card of grey
                            // ticks (UI review 24-Oct #6).
                            SectionCard(
                              child:
                                  groupByWeek([
                                    for (final r in data.runs)
                                      if (!r.missing) r,
                                  ], _now).first.runs.isNotEmpty
                                  ? WeekStrip(
                                      runs: data.runs,
                                      zones: services.hrZones,
                                      now: _now,
                                    )
                                  : Row(
                                      key: const ValueKey('week-empty'),
                                      children: [
                                        Text(
                                          'YOUR WEEK',
                                          style: RunSoloType.micro11.copyWith(
                                            color: t.inkSecondary,
                                          ),
                                        ),
                                        const Spacer(),
                                        Text(
                                          'No runs yet this week',
                                          style: RunSoloType.label13.copyWith(
                                            color: t.inkSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                            const SizedBox(height: Space.x16),
                          ],
                        ],
                      );
                    },
                  ),
                  if (settings.recordMode != RecordMode.treadmill &&
                      perms != null &&
                      !perms.canRecord)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x16),
                      child: InkWell(
                        onTap: () => _start(null),
                        child: Text(
                          perms.coarseOnly
                              ? 'Location is approximate. Precise is needed for pace.'
                              : 'Location permission needed before you can record.',
                          style: text.labelLarge?.copyWith(color: t.semDanger),
                        ),
                      ),
                    ),
                  // The last run by km, the VO2 and 5K figures, and the
                  // training paces: each only when it has something real.
                  if ((_data, _runs) case (final load?, final runs?))
                    HomeDataCards(
                      // Keyed: a line appearing above must not drop its cache.
                      key: const ValueKey('home-data-cards'),
                      onTest: () =>
                          _start(laneUnlockApply(engine.IdentityLane.aerobic)),
                      load: load,
                      runs: runs,
                      units: settings.units,
                      now: _now,
                      onOpenRun: _openRun,
                      onOpenProgress: _openProgress,
                    ),
                  FutureBuilder<List<RunSummary>>(
                    future: _runs,
                    builder: (context, snap) {
                      final runs =
                          (snap.data ?? const <RunSummary>[])
                              .where((r) => !r.missing)
                              .toList()
                            ..sort((a, b) => b.start.compareTo(a.start));
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PaceNudgeLine(runs: runs, now: _now),
                          ReadinessLine(runs: runs, now: _now),
                          CooperHomeLine(runs: runs, onOpen: _openRun),
                          FutureBuilder<engine.HomeEstimates?>(
                            future: _estimates,
                            builder: (context, estimateSnap) =>
                                FutureBuilder<String?>(
                                  future: _raceLine,
                                  builder: (context, raceSnap) =>
                                      RecentActivity(
                                        runs: runs,
                                        units: settings.units,
                                        now: _now,
                                        onOpen: _openRun,
                                        onShowAll: widget.onShowHistory,
                                        estimates: estimateSnap.data,
                                        moreLine: raceSnap.data,
                                        onMore: _openProgress,
                                      ),
                                ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: Space.x8),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HomeData {
  const _HomeData(
    this.runs,
    this.scores,
    this.snapshot, {
    this.failed = false,
    this.localPaused = const {},
    this.midNote,
  });
  final bool failed;

  /// Why the latest long run did not count for MID, if known.
  final String? midNote;

  /// The weeks the runner paused herself or himself (Undo can lift these).
  final Set<int> localPaused;

  /// Built once per load, not per rebuild.
  final ProgressSnapshot snapshot;
  final List<RunSummary> runs;
  final Map<engine.IdentityLane, engine.IdentityScore> scores;
}

/// One recommended session with its reason. Start opens setup preset to it;
/// Change opens the same screen to pick something else.
/// Home's coach slot: the coach's next session and line, or, for a runner who
/// turned the companion on before check-ins, a prompt to look and agree.
/// Nothing at all when the companion is off, offline or has nothing to say.
class _CoachSlot extends StatelessWidget {
  const _CoachSlot({required this.controller, required this.now});
  final CompanionController controller;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    if (controller.needsReconsent) {
      return Padding(
        padding: const EdgeInsets.only(top: Space.x16),
        child: SectionCard(
          key: const ValueKey('home-coach-reconsent'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'YOUR COACH HAS NEW CHECK-INS',
                style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
              ),
              const SizedBox(height: Space.x4),
              Text(
                'It can ask how you feel before a run and move a session '
                'for you. Have a look, then agree to keep it going.',
                style: RunSoloType.body15.copyWith(color: t.inkPrimary),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const CompanionScreen()),
                  ),
                  child: const Text('See what is new'),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final next = controller.coachNext;
    if (next == null || !CoachNextCard.visible(next, now)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: Space.x16),
      child: CoachNextCard(next: next, now: now),
    );
  }
}

/// Start and Change, fixed under the hero's pages.
class _HeroFooter extends StatelessWidget {
  const _HeroFooter({
    required this.startLabel,
    required this.onStart,
    required this.onChange,
    this.why,
  });
  final String? why;
  final String startLabel;
  final VoidCallback onStart;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Ledger.radiusButton),
    );
    final buttons = Row(
      children: [
        Expanded(
          child: FilledButton(
            key: const ValueKey('home-start'),
            style: FilledButton.styleFrom(
              backgroundColor: Ledger.heroInk,
              foregroundColor: Ledger.hero,
              minimumSize: const Size(48, 56),
              shape: shape,
            ),
            onPressed: onStart,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: CapsText(startLabel),
            ),
          ),
        ),
        const SizedBox(width: Space.x8),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: Ledger.heroInk,
            side: const BorderSide(color: Ledger.heroInkMuted),
            minimumSize: const Size(48, 56),
            shape: shape,
          ),
          onPressed: onChange,
          child: const Text('Change'),
        ),
      ],
    );
    if (why == null) return buttons;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          why!,
          key: const ValueKey('home-hero-why'),
          style: RunSoloType.body15.copyWith(
            color: Ledger.heroInk,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: Space.x8),
        buttons,
      ],
    );
  }
}

class _GetBetter extends StatelessWidget {
  const _GetBetter({
    required this.reason,
    this.summary,
    this.target,
    this.planLabel,
    this.onPlan,
    this.warning,
    this.anywayLabel,
    this.onAnyway,
  });
  final String? reason;

  /// The plan's "This week: 2 of 3 done · Next: ..." line, when one runs.
  final String? summary;

  /// The pace the session aims at, when there is an estimate.
  final String? target;

  /// The link to the Plan screen (or to build a plan).
  final String? planLabel;
  final VoidCallback? onPlan;

  /// The "don't overdo it" notice, when this week is running hot.
  final Widget? warning;

  /// While the warning is up, the planned hard session as a secondary link.
  final String? anywayLabel;
  final VoidCallback? onAnyway;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    // Nothing to say (still loading): no empty card.
    if (reason == null &&
        summary == null &&
        target == null &&
        warning == null &&
        anywayLabel == null &&
        planLabel == null) {
      return const SizedBox.shrink();
    }
    // A plain Ledger card: the hero is the screen's one block of colour.
    return Container(
      key: const ValueKey('home-get-better'),
      width: double.infinity,
      padding: const EdgeInsets.all(Ledger.cardPad),
      decoration: BoxDecoration(
        color: t.bgRaised,
        borderRadius: BorderRadius.circular(Ledger.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (reason != null)
            Text(
              'HOW TO GET BETTER',
              style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
            ),
          if (summary != null) ...[
            const SizedBox(height: Space.x4),
            Text(
              summary!,
              key: const ValueKey('home-plan-line'),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ],
          if (reason != null) ...[
            const SizedBox(height: Space.x4),
            Text(
              reason!,
              key: const ValueKey('home-recommendation'),
              style: RunSoloType.body15.copyWith(
                color: summary == null ? t.inkPrimary : t.inkSecondary,
              ),
            ),
          ],
          if (target != null) ...[
            const SizedBox(height: Space.x4),
            Text(
              target!,
              key: const ValueKey('home-plan-target'),
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ],
          if (warning != null) ...[const SizedBox(height: Space.x12), warning!],
          if (anywayLabel != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('home-do-anyway'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: onAnyway,
                child: Text(anywayLabel!),
              ),
            ),
          if (planLabel != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('home-plan-link'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: Space.x12),
                ),
                onPressed: onPlan,
                child: Text(planLabel!),
              ),
            ),
        ],
      ),
    );
  }
}
