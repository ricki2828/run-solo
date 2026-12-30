import 'dart:async';

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_overlay/supreme_overlay.dart' show SlotKind;
import 'package:supreme_visuals/supreme_visuals.dart'
    show
        DeltaChip,
        DuelBar,
        EffortBelt,
        LaneMark,
        PackLaneStrip,
        SkylineBlock,
        TraceStamp,
        UsualLineColumns,
        VisualLook,
        deltaTone,
        signed;

import '../app/format.dart';
import '../app/routes.dart';
import '../app/quest_sync.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../platform/hs_brief.dart';
import '../state/block_plan.dart';
import '../state/boards.dart';
import '../state/companion.dart';
import '../state/history_store.dart';
import '../state/history_weeks.dart' show groupByWeek;
import '../state/load_guard.dart';
import '../state/max_hr.dart';
import '../state/overlay_host.dart' show OverlayHost;
import '../state/sessions.dart';
import '../state/settings.dart';
import '../state/training_week.dart';
import '../theme/caps_text.dart';
import '../theme/hero_colour.dart';
import '../theme/supreme.dart';
import '../theme/visual_look.dart';
import '../widgets/home_hero.dart';
import '../widgets/scroll_compress.dart';
import 'start_screen.dart' show StartArgs;
import '../widgets/two_tone_line.dart';
import '../widgets/week_strip.dart';
import '../widgets/chrome.dart';
import '../widgets/goal_picker.dart';
import '../state/home_progress.dart';
import '../theme/ledger_tokens.dart' show ledgerSecondary;
import '../theme/theme.dart';
import '../theme/lanes.dart';
import '../theme/zones.dart';
import '../state/progress_snapshot.dart';
import '../widgets/home_motion/last_run_card.dart';
import '../widgets/home_b/home_b.dart';
import '../widgets/pace_nudge_line.dart';
import '../widgets/readiness_line.dart';
import '../widgets/rebuild_at_midnight.dart';
import '../widgets/load_warning.dart';
import '../widgets/section_card.dart';
import 'companion_screen.dart';
import 'progress_screen.dart';
import 'cooper_suggest_card.dart';
import 'home_hero_data.dart';
import 'home_last_run.dart';
import 'milestone_screen.dart';

/// Home answers one thing: what to run next. The hero, the pack and the week;
/// the figures live on Progress. The reusable pieces live in `widgets/home_b/home_b.dart`.
///
/// Start opens setup with the saved session unchanged.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.now,
    this.onShowHistory,
    this.onShowProgress,
    this.snapshot,
    this.hsBrief,
  });

  /// Injected for tests; defaults to reading Health Supreme's cached brief.
  final Future<HsBrief?> Function()? hsBrief;

  /// Injected for tests and goldens; defaults to [buildProgressSnapshot] over
  /// the runs Home loaded.
  final ProgressSnapshot? snapshot;

  /// Injected for tests; defaults to the wall clock.
  final DateTime Function()? now;

  /// The week page switches the shell to the History tab.
  final VoidCallback? onShowHistory;

  /// Switches the shell to Progress. Standalone Home pushes Progress.
  final VoidCallback? onShowProgress;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  Future<List<RunSummary>>? _runs;

  /// Health Supreme's fresh readiness brief, or null (absent, stale, bad).
  Future<HsBrief?>? _brief;
  Future<engine.HomeEstimates?>? _estimates;

  /// The estimates as Home gave them [raceLookback] ago (the race duel).
  Future<engine.HomeEstimates?>? _estimatesThen;
  Future<String?>? _midNote;
  Future<Map<engine.IdentityLane, engine.IdentityScore>?>? _scores;
  Future<_HomeData>? _data;
  PermissionSnapshot? _perms;
  HistoryStore? _history;
  Listenable? _settings;
  BlockPlanController? _plans;

  /// Scroll offset for the compressing title and the hero parallax (U5).
  final ScrollCompress _scroll = ScrollCompress();
  late final ScrollController _list = _scroll.follow();

  /// The boards (the last run's best), re-folded with every refresh.
  Future<Boards?>? _boards;

  /// The last run card: its picture, read off the UI isolate once per run
  /// file version ([_pictureKey]: id, file stamp, zones), and its story,
  /// built when an input lands, never in build.
  String? _pictureKey;
  LastRunVisual? _picture;

  /// The run whose picture has been read (or found to have none).
  String? _pictureReadFor;
  LastRunStory? _story;
  int _lastRunGen = 0;

  DateTime get _now => (widget.now ?? DateTime.now)();

  Future<HsBrief?> _readBrief() =>
      (widget.hsBrief ?? HsBriefReader(now: () => _now).read)();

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
      setState(() {
        _brief = _readBrief();
      });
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
    // Units or heart-rate zones changed: the last run card says it again.
    final settings = AppServices.of(context).settings;
    if (_settings != settings) {
      _settings?.removeListener(_onSettingsChanged);
      _settings = settings..addListener(_onSettingsChanged);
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
    _settings?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _refresh() {
    final services = AppServices.of(context);
    _runs = services.history.list();
    _brief = _readBrief();
    // A failed fold only means no best on the last run card.
    _boards = services.history.boards().then<Boards?>(
      (b) => b,
      onError: (_) => null,
    );
    _loadEstimates();
    unawaited(_loadLastRun(services));
    final runs = _runs!, scores = _scores;
    // Cached map cards of deleted runs go.
    unawaited(
      runs.then(
        (r) => services.maps.pruneCards({
          for (final run in r)
            if (!run.missing) run.id,
        }),
      ),
    );
    final settings = services.settings.settings;
    _data = _load(
      runs,
      scores,
      midNote: _midNote,
      now: _now,
      sex: settings.profileSex,
      birthYear: settings.birthYear,
      hr: services.effortHr,
      units: settings.units,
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
    required Units units,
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
      units: units,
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
      // The hero shows the first time only (5K, else 10K); the event row
      // went with the old ESTIMATED TIMES card.
      _estimates = live.prepare().then((_) => live.homeEstimates(units: units));
      // A failed read just means the generic hint stays.
      _midNote = live
          .prepare()
          .then<String?>((_) => live.effortNote(units: units)?.line)
          .catchError((_) => null);
      // A failed read only means the race page has no Then.
      _estimatesThen = live
          .prepare()
          .then<engine.HomeEstimates?>(
            // The same clock as Now (the index's own), one window back.
            (_) => live.homeEstimatesAsOf(
              live.now().subtract(raceLookback),
              units: units,
            ),
          )
          .catchError((_) => null);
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

  /// An empty week is one line, not a card of grey ticks.
  Widget _week(BuildContext context, _HomeData data, AppServices services) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final ran = groupByWeek([
      for (final r in data.runs)
        if (!r.missing) r,
    ], _now).first.runs.isNotEmpty;
    if (ran) {
      return WeekStrip(runs: data.runs, zones: services.hrZones, now: _now);
    }
    return Row(
      key: const ValueKey('week-empty'),
      children: [
        Text(
          'YOUR WEEK',
          style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(width: Space.x8),
        Expanded(
          child: Text(
            'No runs this week',
            textAlign: TextAlign.end,
            style: RunSoloType.label13.copyWith(color: t.inkSecondary),
          ),
        ),
      ],
    );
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

  void _openProgress() {
    if (widget.onShowProgress != null) {
      widget.onShowProgress!();
    } else {
      Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => const ProgressScreen()));
    }
  }

  /// What the coach's week took the place of, one tap away.
  Future<void> _openWeek(
    TrainingWeek week,
    StreakCard streak, {
    VoidCallback? onBuildPlan,
  }) {
    final next = AppServices.of(context).companion?.coachNext;
    return showCoachWeekDetails(
      context,
      week: week,
      line: next == null ? null : CoachNextCard.lineFor(next, _now),
      onBuildPlan: onBuildPlan,
      // The sheet holds the streak as it was: a pause closes it and says so.
      streak: (sheet) => StreakCard(
        bare: true,
        streak: streak.streak,
        firstsDone: streak.firstsDone,
        firstsTotal: streak.firstsTotal,
        now: streak.now,
        undoable: streak.undoable,
        onPause: (back) => _pauseFrom(sheet, back, paused: true),
        onUndoPause: (back) => _pauseFrom(sheet, back, paused: false),
      ),
    );
  }

  Future<void> _pauseFrom(
    BuildContext sheet,
    int back, {
    required bool paused,
  }) async {
    Navigator.of(sheet).pop();
    await _setPause(back, paused: paused);
    if (!mounted) return;
    final which = back == 0 ? 'This week' : 'Last week';
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            paused
                ? '$which is paused. Your streak is safe.'
                : '$which counts again.',
          ),
        ),
      );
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

  void _onSettingsChanged() {
    if (mounted) unawaited(_loadLastRun(AppServices.of(context)));
  }

  /// Works out the last run card off the build: the runs and boards of this
  /// refresh, then (when the run, its file or the zones changed) its picture
  /// from [RunStore.readRun]. A read that gives nothing is not kept, so the
  /// next refresh tries again.
  Future<void> _loadLastRun(AppServices services) async {
    final gen = ++_lastRunGen;
    final List<RunSummary> runs;
    try {
      runs = await _runs!;
    } catch (_) {
      return;
    }
    if (!mounted || gen != _lastRunGen) return;
    Boards? boards;
    final settings = services.settings.settings;
    // Zones from a made-up max heart rate are not the runner's.
    final zones = services.maxHr.source == MaxHrSource.fallback
        ? null
        : services.hrZones;
    final last = lastRunOf(runs);
    LastRunStory? story() => last == null
        ? null
        : buildLastRunStory(
            run: last,
            runs: runs,
            // Never another run's picture.
            visual: _pictureReadFor == last.id ? _picture : null,
            loading: _pictureReadFor != last.id,
            boards: boards,
            zones: zones,
            units: settings.units,
            actual: settings.boardsActual,
          );
    // The figures first; the best lands with the boards (a fold can take a
    // moment on a long history).
    setState(() => _story = story());
    boards = await _boards;
    if (!mounted || gen != _lastRunGen) return;
    if (last == null || !pictureSlotOf(last)) {
      _pictureKey = null;
      _picture = null;
      _pictureReadFor = last?.id;
      setState(() => _story = story());
      return;
    }
    final history = services.history;
    String? stamp;
    try {
      stamp = await history.changeKey(last.id);
    } catch (_) {
      stamp = null;
    }
    if (!mounted || gen != _lastRunGen) return;
    final key = '${last.id}@$stamp@$zones';
    if (key == _pictureKey) {
      setState(() => _story = story());
      return;
    }
    _pictureKey = key;
    setState(() => _story = story());
    final intervals = last.mode == RecordMode.intervals;
    // Sent to an isolate on a phone: built from plain values, never here.
    final picture = await history.readRun(
      last.id,
      lastRunWorker(intervals, zones),
    );
    // A newer read owns the card now.
    if (!mounted || _pictureKey != key) return;
    if (picture == null) _pictureKey = null;
    _picture = picture;
    _pictureReadFor = last.id;
    if (gen == _lastRunGen) {
      setState(() => _story = story());
    } else {
      // A refresh came in while this read was out: it built its card
      // before the picture landed, so build again with it.
      unawaited(_loadLastRun(services));
    }
  }

  /// The last run card; nothing before the first run.
  Widget _lastRun() {
    final story = _story;
    if (story == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.x12),
      child: LastRunCard(
        story: story,
        onTap: () => _openRun(story.run),
        onMilestone: story.milestone == null
            ? null
            : () => showMilestone(
                context,
                story.milestone!,
                story.run.localStart,
              ),
      ),
    );
  }

  void _openRun(RunSummary r) {
    Navigator.of(context).pushNamed(
      r.isFourByFour ? Routes.verdict : Routes.runDetail,
      arguments: r.id,
    );
  }

  /// As Progress's lane blocks spell it.
  static String _laneName(engine.IdentityLane l) => l.name.toUpperCase();

  /// 38 as "38 seconds", 65 as "1 minute 5 seconds".
  static String _spokenGap(int seconds) {
    final m = seconds ~/ 60, s = seconds % 60;
    String unit(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    return [
      if (m > 0) unit(m, 'minute'),
      if (s > 0 || m == 0) unit(s, 'second'),
    ].join(' ');
  }

  /// The hero's pages, each only when it has something real, in a fixed
  /// order: the next session (always), the last 7 days, the lanes, the race
  /// estimate, this week's zone 2 (heart-rate runs only). One picture each
  /// from the shared kit, one figure, at most two short lines; the rest is on
  /// Progress and History.
  List<HeroPage> _heroPages({
    required String nextTitle,
    required bool planned,
    required engine.SessionSpec? nextSpec,
    required _HomeData? data,
    required engine.HomeEstimates? estimates,
    required engine.HomeEstimates? estimatesThen,
    required AppSettings settings,
    required int? age,
    engine.IdentityLane? better,
    required engine.LoadCheck? load,
    required bool warned,
    required String? reason,
    required String? target,
  }) {
    final look = RunVisualLook.onCobalt;
    final title = _capitalised(nextTitle);
    final shape = _sessionLine(title, nextSpec);
    final next = HeroPage(
      id: 'next',
      kicker: planned ? 'NEXT SESSION · PLAN' : 'NEXT SESSION',
      title: title,
      counts: false,
      // The first figure of the title ("8" of "8 × 400 m"), ghosted behind.
      ghost: RegExp(r'^\d+').firstMatch(title)?.group(0),
      // Why this session, said once, on the card that starts it. Under the
      // shape there is room for one more line: the plan's pace, else the
      // reason. A run with no shape (an easy day) has room for both, and an
      // eased plan session says why it is easy.
      lines: shape == null ? [?reason, ?target] : [shape, ?(target ?? reason)],
      // A short phone keeps the last run card on the first screen: the
      // skyline is the shape there, so only the plan's pace stays (a planned
      // session's why is also on setup's Today card); an easy day keeps its
      // one line.
      shortLines: shape == null ? [?(target ?? reason)] : [?target],
      visual: (play, compact) => TraceStamp.skyline(
        blocks: _skyline(nextSpec, look),
        height: compact ? 32 : 52,
        play: play,
        look: look,
      ),
    );
    // Until the runs are read nobody knows what else there is.
    if (data == null) return [next];
    final ready = !data.failed;
    return [
      next,
      // The warning card already says it, and louder.
      if (ready && !warned) ?_weekPage(load, settings.units, data.runs, look),
      if (ready)
        ?_lanePage(data.scores, settings.profileSex, age, better, look),
      ?_racePage(estimates, estimatesThen, look),
      if (ready) ?_zonePage(data, look),
    ];
  }

  /// The next session's blocks: reps full height in ink, recoveries low and
  /// quiet, warm-up and cool-down lowest. A run with no reps (free, easy, a
  /// goal) has none: the stamp's dotted rail.
  static List<SkylineBlock> _skyline(
    engine.SessionSpec? spec,
    VisualLook look,
  ) {
    if (spec == null || spec.workSteps.isEmpty) return const [];
    return [
      for (final (kind, seconds) in Glyph.durations(spec))
        SkylineBlock(
          width: seconds,
          level: switch (kind) {
            GlyphBar.rep => 1,
            GlyphBar.recovery => 0.34,
            GlyphBar.open => 0.22,
          },
          color: switch (kind) {
            GlyphBar.rep => look.ink,
            GlyphBar.recovery => look.ghost,
            GlyphBar.open => look.rail,
          },
        ),
    ];
  }

  /// The next session's shape and rough length in one line ("200 m jog ·
  /// about 40 min"), for a session with work reps only: a free or goal run
  /// has neither. The picker's own words and estimate, so the two never
  /// disagree.
  static String? _sessionLine(String title, engine.SessionSpec? spec) {
    if (spec == null || spec.workSteps.isEmpty) return null;
    var shape = SessionText.structure(spec);
    // The title often is the first half already ("8 × 400 m").
    if (shape.startsWith('$title · ')) {
      shape = shape.substring(title.length + 3);
    }
    final length = 'about ${SessionText.estimateMinutes(spec)} min';
    return shape == title ? _capitalised(length) : '$shape · $length';
  }

  /// Distance in the last 7 days against the usual week: the load check's own
  /// figures, so it needs the same history. Day bars, today outlined, a line
  /// at the usual week's daily share.
  HeroPage? _weekPage(
    engine.LoadCheck? load,
    Units units,
    List<RunSummary> runs,
    VisualLook look,
  ) {
    final km = load?.acuteKm;
    final ratio = load?.distanceRatio;
    if (km == null || ratio == null || km <= 0 || ratio <= 0) return null;
    final usual = km / ratio;
    final (days, letters) = lastSevenDays(runs, _now);
    final percent = ((ratio - 1) * 100).round();
    return HeroPage(
      id: 'week',
      kicker: 'LAST 7 DAYS',
      title: Fmt.distance1(km * 1000, units),
      // More is not better or worse here: the load warning judges that.
      chip: DeltaChip(
        text: percent == 0
            ? 'About usual'
            : '${signed('${percent.abs()}%', percent.toDouble())} vs usual',
        look: look,
      ),
      lines: ['Your usual week: ${Fmt.distance1(usual * 1000, units)}.'],
      onTap: widget.onShowHistory,
      visual: (play, compact) => UsualLineColumns(
        values: days,
        usual: usual / 7,
        usualLabel: 'DAILY USUAL',
        highlight: days.length - 1,
        colors: [
          for (var i = 0; i < days.length; i++)
            i == days.length - 1 ? look.accent : look.ghost,
        ],
        labels: compact ? null : letters,
        height: compact ? 40 : 52,
        // The values, not the key and seven letters.
        semanticLabel: weekColumnsLabel(
          days,
          _now,
          usual / 7,
          (m) => Fmt.distance1(m, units),
        ),
        play: play,
        look: look,
      ),
    );
  }

  /// This calendar week's heart-rate samples, as the week strip counts them.
  /// Only runs with heart rate have any, so no strap, no page; zones from a
  /// made-up max HR are not the runner's, so no page then either.
  HeroPage? _zonePage(_HomeData data, VisualLook look) {
    final services = AppServices.of(context);
    if (services.maxHr.source == MaxHrSource.fallback) return null;
    final days = WeekStrip.daysOf(data.runs, services.hrZones, _now);
    var zone2 = 0.0, all = 0.0;
    final byZone = List<double>.filled(5, 0);
    for (final day in days) {
      zone2 += day[2];
      for (var z = 1; z <= 5; z++) {
        all += day[z];
        byZone[z - 1] += day[z];
      }
    }
    // "0 min" is no insight: no page.
    if (all <= 0 || (zone2 / 60).round() == 0) return null;
    final brightness = Theme.of(context).brightness;
    return HeroPage(
      id: 'zone2',
      kicker: 'THIS WEEK',
      title: '${(zone2 / 60).round()} min',
      // The streak is in the week card below.
      lines: const ['In heart-rate zone 2.'],
      onTap: _openProgress,
      // On white: every zone colour is under 1.6:1 against cobalt, so the
      // belt gets a backing, as on the last run card.
      visual: (play, compact) => Container(
        padding: const EdgeInsets.all(Space.x4),
        decoration: BoxDecoration(
          color: HeroColour.onField,
          borderRadius: BorderRadius.circular(Space.x8),
        ),
        child: EffortBelt(
          weights: byZone,
          colors: [
            for (var z = 1; z <= 5; z++) HrZones.distribution(z, brightness),
          ],
          thickness: compact ? 12 : 16,
          play: play,
          look: RunVisualLook.card,
        ),
      ),
    );
  }

  /// The first estimate now against the same distance as Home gave it
  /// [raceLookback] ago; Now alone when there was none then. The source
  /// line stays: it says what the time comes from (and how old it is).
  HeroPage? _racePage(
    engine.HomeEstimates? estimates,
    engine.HomeEstimates? then,
    VisualLook look,
  ) {
    final times = estimates?.rows ?? const <engine.HomeEstimateRow>[];
    if (times.isEmpty) return null;
    final duel = raceDuel(times, then?.rows ?? const []);
    final change = duel?.changeSeconds;
    final weeks = raceLookback.inDays ~/ 7;
    final gap = change == null ? null : clockGap(change);
    return HeroPage(
      id: 'race',
      kicker: 'RACE ESTIMATE',
      title: '${times.first.label} ${times.first.time}',
      rises: true,
      chip: change == null
          ? null
          : DeltaChip(
              text: change == 0
                  ? 'Same as $weeks wk ago'
                  : signed(gap!, change.toDouble()),
              tone: deltaTone(change.toDouble(), lowerIsBetter: true),
              semanticLabel: change == 0
                  ? 'The same as $weeks weeks ago'
                  : '${_spokenGap(change.abs())} '
                        '${change < 0 ? 'faster' : 'slower'} than $weeks '
                        'weeks ago',
              look: look,
            ),
      lines: [...?estimates?.sourceLines.take(1)],
      onTap: _openProgress,
      visual: duel == null
          ? null
          : (play, compact) => DuelBar(
              now: duel.nowSeconds.toDouble(),
              nowLabel: 'NOW',
              nowText: duel.nowText,
              then: duel.thenSeconds?.toDouble(),
              thenLabel: raceLookbackLabel,
              thenText: duel.thenText,
              lowerIsBetter: true,
              // Only when Home really had no time then: not while Then is
              // loading or failed, and not when Then was found another way
              // (no fair comparison, so nothing to say).
              baselineLabel: compact || then == null || then.rows.isNotEmpty
                  ? null
                  : 'NO ESTIMATE $raceLookbackLabel',
              semanticLabel: duel.thenText == null
                  ? '${duel.label} now ${duel.nowText}'
                  : '${duel.label} now ${duel.nowText}, $weeks weeks ago '
                        '${duel.thenText}',
              play: play,
              look: look,
            ),
    );
  }

  /// Strongest lane as the figure, every placed lane on one 0-100 rail, and
  /// one sentence: an old score's age first (honesty), else what unlocks
  /// next, else the weakest. The four blocks are on Progress.
  /// Without an age band there is nothing to rank, so no page.
  HeroPage? _lanePage(
    Map<engine.IdentityLane, engine.IdentityScore> scores,
    ProfileSex sex,
    int? age,
    engine.IdentityLane? better,
    VisualLook look,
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
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final best = ranked.first;
    final worst = ranked.last;
    final stale = [
      for (final lane in {best.$1, worst.$1})
        if (scores[lane]!.stale) lane,
    ];
    String old(engine.IdentityLane lane) {
      final s = scores[lane]!;
      return '${_laneName(lane)} is ±${s.uncertaintyPct}% '
          'as of ${Fmt.dayMonth(s.date)}';
    }

    final String line;
    if (stale.isNotEmpty) {
      // Best and worst both old: both named, in one sentence.
      line = stale.map(old).join('; ');
    } else if (locked != null) {
      line = 'Unlock ${_laneName(locked)}: ${HomeLaneBlocks.setBy[locked]}';
    } else if (ranked.length > 1) {
      line = 'Weakest: ${_laneName(worst.$1)} ${worst.$2}';
    } else {
      line = 'Against your age band.';
    }
    return HeroPage(
      id: 'lanes',
      // The unit (every figure is an age-band percentile); the title is
      // the strongest. Short enough for one line at 1.3.
      kicker: 'LANE PERCENTILES',
      title: '${_laneName(best.$1)} ${best.$2}',
      lines: [line],
      onTap: _openProgress,
      visual: (play, compact) => PackLaneStrip.lanes(
        marks: [
          for (final (l, p) in ranked)
            LaneMark(
              value: p.toDouble(),
              color: t.laneFill(l),
              label: '${_laneName(l)} $p',
            ),
        ],
        // A short phone: dots only; the title and the sentence name the
        // lanes that matter.
        showLabels: !compact,
        semanticLabel: [for (final (l, p) in ranked) '${_laneName(l)} $p']
            .join(', '),
        play: play,
        look: look,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final text = Theme.of(context).textTheme;
    final services = AppServices.of(context);
    return SupremeSurface(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          services.settings,
          services.plans,
          services.targetPaces,
          // Whether the coach's week is there decides what else Home shows.
          services.overlay,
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
                          loadDismissed: LoadDismissal.dismissed(
                            settings,
                            _now,
                          ),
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
                          loadDismissed: LoadDismissal.dismissed(
                            settings,
                            _now,
                          ),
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
                        // The coach's week takes the place of the week strip,
                        // the coach's card, the pack and the streak. Without
                        // it (off, no server, an older one) all of them stand
                        // here as before.
                        // The coach's question to agree again comes first.
                        final week = services.companion?.needsReconsent ?? false
                            ? null
                            : services.overlay?.trainingWeek;
                        final streak = StreakCard(
                          bare: true,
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
                          onUndoPause: (back) => _setPause(back, paused: false),
                        );
                        return Column(
                          children: [
                            FutureBuilder<engine.HomeEstimates?>(
                              future: _estimates,
                              builder: (context, estimates) =>
                                  FutureBuilder<engine.HomeEstimates?>(
                                    future: _estimatesThen,
                                    builder: (context, then) => HomeHero(
                                      scroll: _scroll,
                                      pages: _heroPages(
                                        load: planCtx?.loadCheck,
                                        warned: warned,
                                        estimatesThen: then.data,
                                        nextTitle: nextName,
                                        planned: next != null,
                                        nextSpec: nextSpec,
                                        // An easy day gives its own reason
                                        // beside Start, not the hard one's.
                                        reason: hardPick
                                            ? null
                                            : next?.session.reason ??
                                                  rec?.reason,
                                        target: next == null
                                            ? null
                                            : PlanText.targetLine(
                                                next.session,
                                                planCtx?.vdot,
                                                settings.units,
                                                paces: services
                                                    .currentTargetPaces(),
                                              ),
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
                            // The last run, on the first screen: what was
                            // just done, under what to do next.
                            if (data != null) _lastRun(),
                            // The daily check-in (about yesterday) and the week
                            // strip sit above the coach's card; nothing at all
                            // unless the overlay is on (opt-in, owner-only).
                            FutureBuilder<HsBrief?>(
                              future: _brief,
                              builder: (context, brief) => HealthScoreChip(
                                host: services.overlay,
                                now: widget.now ?? DateTime.now,
                                brief: brief.data,
                              ),
                            ),
                            if (services.overlay != null) ...[
                              OverlayHomeSlot(
                                host: services.overlay!,
                                part: OverlayPart.checkin,
                              ),
                              if (week == null)
                                OverlayHomeSlot(
                                  host: services.overlay!,
                                  part: OverlayPart.week,
                                ),
                            ],
                            // Coach "next session" sits right under the hero
                            // (UI review finding 11); empty when there is none.
                            if (services.companion != null)
                              ListenableBuilder(
                                listenable: Listenable.merge([
                                  services.companion!,
                                  services.overlay,
                                ]),
                                builder: (context, _) => _CoachSlot(
                                  controller: services.companion!,
                                  overlay: services.overlay,
                                  now: _now,
                                  week: week,
                                  ranHere: (day) =>
                                      data?.runs.any(
                                        (r) =>
                                            DateUtils.isSameDay(r.start, day),
                                      ) ??
                                      false,
                                  onDetails: () => _openWeek(
                                    week!,
                                    streak,
                                    onBuildPlan:
                                        planView == null &&
                                            data != null &&
                                            !data.failed
                                        ? _openPlan
                                        : null,
                                  ),
                                ),
                              ),
                            if (services.overlay != null)
                              OverlayHomeSlot(
                                host: services.overlay!,
                                part: OverlayPart.health,
                              ),
                            _PlanBlock(
                              warning: warned
                                  ? LoadWarning(
                                      flag: planCtx!.loadCheck.flag!,
                                      now: _now,
                                    )
                                  : null,
                              summary: next == null || planView == null
                                  ? null
                                  : PlanText.homeLine(planView, _now),
                              anywayLabel: hardPick
                                  ? 'Do the $plannedName anyway'
                                  : null,
                              onAnyway: () => _start(plannedApply, ready: true),
                              planLabel: planView == null
                                  ? (data == null || data.failed || week != null
                                        ? null
                                        : 'Build a plan ›')
                                  : planView.finished
                                  ? 'Plan done: ${planView.doneCount} of '
                                        '${planView.totalCount}. Build the next 4 weeks'
                                  : 'See the plan',
                              onPlan: _openPlan,
                            ),
                            const SizedBox(height: Space.x12),
                            // Where you sit in your age band.
                            if (week == null)
                              PackHero(
                                compact: true,
                                loaded: widget.snapshot != null || data != null,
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
                            const SizedBox(height: Space.x12),
                            if (data == null || data.failed) ...[
                              Text(
                                data == null
                                    ? ProgressHeadline.loading.line
                                    : ProgressHeadline.failed.line,
                                style: RunSoloType.body15.copyWith(
                                  color: t.inkSecondary,
                                ),
                              ),
                              const SizedBox(height: Space.x12),
                            ],
                            // The week and the streak, one card.
                            if (week == null)
                              SectionCard(
                                key: const ValueKey('home-week'),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (data != null) ...[
                                      // One week card: the overlay's, when it shows one.
                                      ListenableBuilder(
                                        listenable: Listenable.merge([
                                          services.overlay,
                                          services.overlay?.overlay,
                                        ]),
                                        builder: (context, _) =>
                                            OverlayHomeSlot.hasWeek(
                                              services.overlay,
                                            )
                                            ? const SizedBox.shrink()
                                            : Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: Space.x12,
                                                ),
                                                child: _week(
                                                  context,
                                                  data,
                                                  services,
                                                ),
                                              ),
                                      ),
                                    ],
                                    streak,
                                  ],
                                ),
                              ),
                            const SizedBox(height: Space.x12),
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
                            style: text.labelLarge?.copyWith(
                              color: t.semDanger,
                            ),
                          ),
                        ),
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
                            FutureBuilder<HsBrief?>(
                              future: _brief,
                              builder: (context, brief) => RebuildAtMidnight(
                                now: () => _now,
                                builder: (_) => ReadinessLine(
                                  runs: runs,
                                  now: _now,
                                  brief: brief.data,
                                ),
                              ),
                            ),
                            CooperHomeLine(runs: runs, onOpen: _openRun),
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
      ),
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
  const _CoachSlot({
    required this.controller,
    required this.now,
    this.overlay,
    this.week,
    this.onDetails,
    this.ranHere,
  });

  /// This week with every sport in it, when the server sends it.
  final TrainingWeek? week;
  final VoidCallback? onDetails;
  final bool Function(DateTime day)? ranHere;
  final CompanionController controller;
  final OverlayHost? overlay;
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
                style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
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
    if (week case final w?) {
      final days = overlay?.overlay;
      return Padding(
        padding: const EdgeInsets.only(top: Space.x16),
        child: CoachWeekBlock(
          week: w,
          now: now,
          next: next,
          changes: overlay?.coachChanges ?? const [],
          onUndo: overlay?.undoCoach,
          onDetails: onDetails!,
          runTitle: (day) => days?.snapshot?.week
              ?.slotsOn(day)
              .where((s) => s.kind == SlotKind.run && s.title.isNotEmpty)
              .firstOrNull
              ?.title,
          ownPlan: days?.snapshot?.week?.source == 'app_plan',
          ranHere: ranHere,
          asOf: overlay?.trainingWeekAsOf,
          canEdit: days?.isEditable,
          // The check-in card above opens on that day, as from the old strip.
          onEdit: days == null ? null : (day) => days.editingDay = day,
        ),
      );
    }
    if (next == null || !CoachNextCard.visible(next, now)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: Space.x16),
      child: CoachNextCard(
        next: next,
        now: now,
        changes: overlay?.coachChanges ?? const [],
        onUndo: overlay?.undoCoach,
      ),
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
    const shape = StadiumBorder();
    final buttons = Row(
      children: [
        Expanded(
          child: FilledButton(
            key: const ValueKey('home-start'),
            style: FilledButton.styleFrom(
              backgroundColor: HeroColour.onField,
              foregroundColor: HeroColour.cobalt,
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
            foregroundColor: HeroColour.onField,
            side: BorderSide(color: HeroColour.mark),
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
            color: HeroColour.onField,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: Space.x8),
        buttons,
      ],
    );
  }
}

/// What sits right under the hero when there is something to act on: the
/// plan, the "don't overdo it" notice and the way past it.
class _PlanBlock extends StatelessWidget {
  const _PlanBlock({
    this.summary,
    this.planLabel,
    this.onPlan,
    this.warning,
    this.anywayLabel,
    this.onAnyway,
  });

  /// The plan's "This week: 2 of 3 done · Next: ..." line, when one runs.
  final String? summary;

  /// The link to the Plan screen (or to build a plan).
  final String? planLabel;
  final VoidCallback? onPlan;

  /// The "don't overdo it" notice, when this week is running hot.
  final Widget? warning;

  /// While the warning is up, the planned hard session as a secondary link.
  final String? anywayLabel;
  final VoidCallback? onAnyway;

  @override
  Widget build(BuildContext context) => Padding(
    key: const ValueKey('home-plan-block'),
    padding: const EdgeInsets.only(top: Space.x8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (warning != null) ...[const SizedBox(height: Space.x4), warning!],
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
        if (summary != null) ...[
          const SizedBox(height: Space.x4),
          TwoToneLine(summary!, key: const ValueKey('home-plan-line')),
        ],
        if (planLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.x4),
            child: OutlinedButton(
              key: const ValueKey('home-plan-link'),
              style: ledgerSecondary(
                Theme.of(context).extension<RunSoloTokens>()!,
              ),
              onPressed: onPlan,
              child: Text(planLabel!, textAlign: TextAlign.center),
            ),
          ),
      ],
    ),
  );
}
