import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueNotifier, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/event_names.dart';
import '../app/perf_diagnostics.dart';
import '../app/routes.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../platform/hs_brief.dart';
import '../platform/host_caps.dart';
import '../platform/session_codec.dart';
import '../state/block_plan.dart';
import '../state/coach_briefing.dart' show BriefingChoice;
import '../state/companion.dart'
    show CoachSession, coachSlug, companionSessionRef;
import '../state/start_briefing.dart';
import '../state/courses.dart';
import '../app/format.dart';
import '../state/history_store.dart';
import '../state/live_context.dart';
import '../state/quests/quest_live.dart';
import '../state/max_hr.dart';
import '../state/load_guard.dart';
import '../state/recording_controller.dart';
import '../state/sessions.dart';
import '../state/settings.dart';
import '../state/target_pace.dart';
import '../state/today_target.dart';
import '../state/voice_coach_plan.dart';
import '../theme/caps_text.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';
import '../widgets/goal_picker.dart';
import '../widgets/mode_chip.dart';
import '../widgets/rebuild_at_midnight.dart';
import '../widgets/recovery_proposal_line.dart';
import '../widgets/start_load_line.dart';
import '../widgets/start_today_card.dart';
import '../widgets/structure_glyph.dart';
import '../widgets/today_target_line.dart';
import '../widgets/value_stepper.dart';
import 'custom_builder_screen.dart';
import 'follow_route_sheet.dart';
import 'ready_screen.dart';
import 'intervals_sheet.dart';
import 'watch_sheet.dart';

/// The live compare at Start ([kLiveCompare]); tests turn it on to check
/// what `start()` is handed.
@visibleForTesting
bool debugLiveCompareAtStart = kLiveCompare;

/// Arguments for [Routes.start] when Home sends the runner straight to the
/// Ready screen ([readyFirst]) on a preset session.
class StartArgs {
  const StartArgs({this.preset, this.readyFirst = false, this.note});
  final AppSettings Function(AppSettings)? preset;
  final bool readyFirst;

  /// One plain line for a typed deep link (what the link asked for).
  final String? note;
}

/// Start (plan §3.2, design brief A8): INTERVALS / LAPS / FREE. Tapping
/// INTERVALS opens the sheet; the picked session shows as the session card
/// (reps and recovery steppers only, D2; anything else is Save as custom).
/// Cue toggles, strap status, START. Typed start errors map to copy here;
/// permission errors route to the checklist.
class StartScreen extends StatefulWidget {
  const StartScreen({
    super.key,
    this.preset,
    this.readyFirst = false,
    this.note,
    this.hsBrief,
  });

  /// A line for a link that opened Start (never starts a run).
  final String? note;

  /// Injected for tests; defaults to reading Health Supreme's cached brief.
  final Future<HsBrief?> Function()? hsBrief;

  /// Home's session button: open the Ready screen at once, on the preset.
  /// Backing out of Ready goes back to Home; its CHANGE link opens this
  /// picker instead.
  final bool readyFirst;

  /// Home's recommendation: setup opens on it. It is kept only if a run
  /// starts or the runner picks something else here; backing out puts the
  /// saved run type back.
  final AppSettings Function(AppSettings)? preset;

  @override
  State<StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<StartScreen> with WidgetsBindingObserver {
  /// Which test the TESTS run type starts (founder 28-Sep: tests are a run
  /// type alongside the others). Cooper stays the default.
  String _pickedTest = 'cooper';

  bool _starting = false;
  String? _error;

  /// First-run cards shown on this visit: they stay up until the runner
  /// leaves the setup screen, then never again.
  final Set<String> _introsUp = {};

  void _keepIntrosSeen() {
    final c = _services?.settings;
    if (c == null || _introsUp.every(c.settings.introsShown.contains)) return;
    final seen = Set.of(_introsUp);
    scheduleMicrotask(
      () =>
          c.update((s) => s.copyWith(introsShown: {...s.introsShown, ...seen})),
    );
  }

  /// Ready's "On a treadmill" choice for this visit (intervals and the
  /// 12-minute test). Not remembered; the incline is (settings).
  final ValueNotifier<bool> _onBelt = ValueNotifier<bool>(false);

  /// Whether this run can be run on a treadmill: the 12-minute test, and
  /// intervals (a distance rep ends on the runner's REP DONE tap). Not a goal,
  /// the event or a Bronco; not on iOS, whose recorder has no treadmill
  /// sessions yet.
  bool _beltAllowed(AppSettings s, {RecordMode? testMode}) {
    if (testMode != null || s.goalRun) return false;
    if (defaultTargetPlatform == TargetPlatform.iOS) return false;
    switch (s.lastMode) {
      case RecordMode.cooper:
        return _pickedTest == 'cooper';
      case RecordMode.intervals:
        final spec = AppServices.of(context).pickedSession;
        return spec.templateId != engine.SessionSpec.parkrunId;
      case RecordMode.laps ||
          RecordMode.free ||
          RecordMode.trail ||
          RecordMode.treadmill:
        return false;
    }
  }

  /// The treadmill incline this run starts with, or null outdoors.
  double? _beltIncline(AppSettings s, {RecordMode? testMode}) =>
      _beltAllowed(s, testMode: testMode) && _onBelt.value
      ? s.treadmillIncline.toDouble()
      : null;

  /// Follow a route: the route picked for this run (Free, Trail and Goal);
  /// not remembered, each run chooses its own.
  engine.SavedRoute? _route;

  /// K1 / A10.10: the event's START waits for a fix (pre-start probe,
  /// #54). Ready = a fix in the last 5 s at 20 m or better.
  static const double gpsReadyAccuracyM = 20;
  StreamSubscription<RecorderEvent>? _probeSub;
  bool _probing = false;
  GpsProbeEvent? _probe;

  /// What the Ready screen shows of the probe. The picker owns the probe so
  /// the course and the goal gate keep working when Ready is closed.
  final ValueNotifier<GpsProbeEvent?> _probeLive = ValueNotifier(null);

  /// The Ready screen is up: the GPS warm-up runs for every run type, so
  /// the fix is ready by GO.
  bool _readyOpen = false;

  /// A context inside this screen's Ledger wrap. Sheets take their theme
  /// from the context they open from; the State's own sits above the wrap.
  BuildContext? _themed;
  BuildContext get _sheetContext => _themed ?? context;

  /// [StartScreen.readyFirst] until Ready has opened, so the picker never
  /// flashes behind it.
  late bool _readyPending = widget.readyFirst;

  /// The runner tapped CHANGE on Ready: stay on the picker.
  bool _wantPicker = false;

  /// The recorder started: the route swap to the recording screen is under
  /// way, so nothing here pops or sets state any more.
  bool _runStarted = false;

  bool get _gpsReady {
    final p = _probe;
    return p != null &&
        p.fix &&
        p.accuracyM != null &&
        p.accuracyM! <= gpsReadyAccuracyM;
  }

  bool _autoReadyDone = false;

  void _autoReady() {
    if (!widget.readyFirst || _autoReadyDone || !mounted) return;
    _autoReadyDone = true;
    unawaited(_openReady());
  }

  SettingsController? _presetController;
  AppSettings? _presetBefore;
  AppSettings? _presetApplied;
  bool _presetKept = false;

  /// Two preset Starts can overlap when a link replaces an open one (the new
  /// one initialises before the old one disposes). Only the newest restores,
  /// and to the settings from before the first of them.
  /// "Make it easy" was tapped on the recovery proposal: the same easy run
  /// as Home's warned one, so the zone 2 voice watch applies too.
  bool _madeEasy = false;

  static int _presetGen = 0;
  static AppSettings? _pendingBefore;
  static AppSettings? _lastApplied;
  int? _myPresetGen;

  static bool _samePick(AppSettings a, AppSettings b) =>
      a.lastMode == b.lastMode &&
      a.goalRun == b.goalRun &&
      a.goalId == b.goalId &&
      a.sessionId == b.sessionId;

  /// Health Supreme's fresh readiness brief for the proposal line, or null.
  Future<HsBrief?>? _brief;

  /// The brief once [_brief] has resolved, for the voice coach's config at Start (no await there). Null
  /// until the first read lands or when it failed; a later read replaces it when it lands.
  HsBrief? _briefNow;
  int _briefGen = 0;

  Future<HsBrief?> _readBrief() {
    // The last value stays until the new read lands (VoiceCoachPlan re-checks its age at Start).
    final gen = ++_briefGen;
    final read =
        (widget.hsBrief ??
        HsBriefReader(now: () => _services?.now() ?? DateTime.now()).read)();
    return read.then(
      (b) {
        // A newer read may have started: only the latest one lands.
        if (mounted && gen == _briefGen) _briefNow = b;
        return b;
      },
      // A failed read is "no brief", also when no FutureBuilder is mounted to take the error.
      onError: (Object _) {
        if (mounted && gen == _briefGen) _briefNow = null;
        return null;
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _onBelt.addListener(_syncProbe);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _keepIntrosSeen();
    final c = _presetController, before = _presetBefore;
    final latest = _myPresetGen != null && _myPresetGen == _presetGen;
    if (latest) {
      _pendingBefore = null;
      _lastApplied = null;
    }
    if (latest &&
        c != null &&
        before != null &&
        !_presetKept &&
        _presetApplied != null &&
        _samePick(c.settings, _presetApplied!)) {
      scheduleMicrotask(
        () => c.update(
          (s) => s.copyWith(
            lastMode: before.lastMode,
            goalRun: before.goalRun,
            goalId: before.goalId,
            sessionId: before.sessionId,
          ),
        ),
      );
    }
    WidgetsBinding.instance.removeObserver(this);
    _onBelt.removeListener(_syncProbe);
    _onBelt.dispose();
    _plans?.removeListener(_onPlanChanged);
    _stopProbe();
    _stopStrap();
    _probeLive.dispose();
    super.dispose();
  }

  /// The probe runs only while the event is picked and Start is in front.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncProbe();
      _reloadRuns();
      if (mounted) {
        setState(() {
          _brief = _readBrief();
        });
      }
    } else {
      _stopProbe();
      _stopStrap();
    }
  }

  /// The saved HR strap is wanted while Start/Ready is up, for every run type:
  /// a treadmill run has no GPS probe and still needs its strap connected at GO.
  /// Separate from the GPS probe, so the belt switch on Ready (which stops the
  /// probe) never lets the strap go.
  bool _hunting = false;

  void _syncStrap() {
    if (!mounted) return;
    final want =
        AppServices.of(context).settings.settings.goalRun || _readyOpen;
    final rec = AppServices.of(context).recorder;
    if (want && !_hunting) {
      _hunting = true;
      unawaited(rec.startStrapHunt().catchError((_) {}));
    } else if (!want && _hunting) {
      _stopStrap();
    }
  }

  void _stopStrap() {
    if (!_hunting) return;
    _hunting = false;
    final services = _services;
    if (services != null) {
      unawaited(services.recorder.stopStrapHunt().catchError((_) {}));
    }
  }

  void _syncProbe() {
    if (!mounted) return;
    _syncStrap();
    // The probe runs for every goal: each starts at the Start press and
    // counts distance from the first fix (plan §G, Q1).
    final want =
        AppServices.of(context).settings.settings.lastMode !=
            RecordMode.treadmill &&
        !_onBelt.value &&
        (AppServices.of(context).settings.settings.goalRun || _readyOpen);
    if (want && !_probing) {
      final rec = AppServices.of(context).recorder;
      _probing = true;
      _probeSub = rec.events.listen((e) {
        if (e is GpsProbeEvent && mounted) {
          setState(() => _probe = e);
          _probeLive.value = e;
        }
      });
      unawaited(rec.startGpsProbe().catchError((_) {}));
    } else if (!want && _probing) {
      _stopProbe();
    }
  }

  void _stopProbe() {
    if (!_probing) return;
    _probing = false;
    _probeSub?.cancel();
    _probeSub = null;
    _probe = null;
    _probeLive.value = null;
    final services = _services;
    if (services != null) {
      unawaited(services.recorder.stopGpsProbe().catchError((_) {}));
    }
  }

  AppServices? _services;

  /// PD2 / A10.10: the runner swapped the event's target to its other
  /// choice (prediction vs PB), for [_targetGoal] (goal and course) only.
  bool _targetSwapped = false;
  String? _targetGoal;

  /// The event's course board key for the LiveContext and the target line;
  /// null for other goals or an unknown course.
  String? _courseKeyFor(AppSettings s) {
    final course = s.eventRun ? _course : null;
    return course == null
        ? null
        : engine.ComparisonKey.parkrunOf(courseId: course);
  }

  /// A new goal or course resets the swap: its choices are different.
  static String _targetKeyOf(AppSettings s, String? courseKey) =>
      '${s.goalId}|${courseKey ?? ''}';

  /// K1 course at Start (A10.10): History's runs (index rows, no decode),
  /// loaded once; the course follows the probe's position until the runner
  /// picks one ([_coursePicked], where a null pick means "somewhere else").
  List<RunSummary>? _runs;
  bool _coursePicked = false;
  String? _pickedCourse;

  /// The event's course: the runner's pick, else the nearest known start
  /// within 150 m of a ready fix; null = unknown (races the 5K board and is
  /// tagged after the run).
  String? get _course {
    if (_coursePicked) return _pickedCourse;
    final p = _probe;
    final runs = _runs;
    if (!_gpsReady || p!.lat == null || p.lon == null || runs == null) {
      return null;
    }
    return courseAt(runs, p.lat!, p.lon!);
  }

  Future<void> _pickCourse(CourseLabels labels) async {
    final t = Theme.of(_sheetContext).extension<RunSoloTokens>()!;
    final picked = await showModalBottomSheet<(String?,)>(
      context: _sheetContext,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Space.screenGutter),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('WHICH COURSE?', style: RunSoloType.title28),
              const SizedBox(height: Space.x8),
              for (final c in labels.courseIds)
                ListTile(
                  key: ValueKey('start-course-$c'),
                  minTileHeight: 56,
                  contentPadding: EdgeInsets.zero,
                  title: Text(labels.labelOf(c)),
                  // Selected colour is the text colour on Ledger: the check
                  // is what marks the pick.
                  selected: c == _course,
                  trailing: c == _course
                      ? const LaneIcon(LaneIcons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop((c,)),
                ),
              ListTile(
                key: const ValueKey('start-course-none'),
                minTileHeight: 56,
                contentPadding: EdgeInsets.zero,
                title: const Text('Somewhere new'),
                subtitle: Text(
                  'Races your 5K best. The course is worked out after the '
                  'run.',
                  style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                ),
                selected: _course == null,
                trailing: _course == null
                    ? const LaneIcon(LaneIcons.check)
                    : null,
                onTap: () => Navigator.of(context).pop((null,)),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _coursePicked = true;
      _pickedCourse = picked.$1;
    });
  }

  /// False on Android 14: the toggle is disabled with a reason.
  bool _volumeKeyLaps = true;
  bool _volumeKeyChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _services = AppServices.of(context);
    // Every way into Start reads the brief once, whichever screen shows first (Home's Ready-first flow never builds
    // the picker, and Start config is built from this read).
    _brief ??= _readBrief();
    _plans ??= _services!.plans..addListener(_onPlanChanged);
    final preset = widget.preset;
    if (preset != null && _presetController == null) {
      final c = _presetController = _services!.settings;
      final gen = _myPresetGen = ++_presetGen;
      // Overlapping with an older preset Start whose pick is still untouched:
      // restore to what was there before it. A pick the runner changed since
      // is theirs, and is what to restore to.
      final carry =
          _pendingBefore != null &&
          _lastApplied != null &&
          _samePick(c.settings, _lastApplied!);
      _presetBefore = carry ? _pendingBefore : c.settings;
      _pendingBefore = _presetBefore;
      // After this build: the update notifies listeners.
      scheduleMicrotask(() {
        // Gone or taken over by a newer preset Start: apply nothing.
        if (!mounted || gen != _presetGen) return;
        // update() changes the settings at once and saves afterwards: note
        // what was applied now, so an overlapping Start or a dispose during
        // the save sees the true state.
        final saving = c.update(preset);
        _presetApplied = c.settings;
        _lastApplied = _presetApplied;
        saving.then((_) {
          if (!mounted || gen != _presetGen) return;
          _autoReady();
        });
      });
    } else if (preset == null) {
      // Home with nothing to preset: Ready on the saved run.
      scheduleMicrotask(_autoReady);
    }
    _syncProbe();
    if (_runs == null) {
      AppServices.of(context).history.list().then((r) {
        if (mounted) {
          setState(() {
            _runs = r;
            _refreshLoad();
          });
        }
      }, onError: (_) {});
    }
    if (_volumeKeyChecked) return;
    _volumeKeyChecked = true;
    // LC1: get the live compare's candidates ready off the UI isolate, so
    // the Start press only plans over them (#59 review P2). PD2's target
    // line reads the same candidates, so it prepares with or without the
    // live compare, and redraws once they land.
    final live = AppServices.of(context).live;
    if (live != null) {
      live.prepare().then((_) {
        if (mounted) setState(_refreshLoad);
      }, onError: (_) {});
    }
    AppServices.of(context).permissions.volumeKeyLapsSupported().then((ok) {
      if (mounted && ok != _volumeKeyLaps) setState(() => _volumeKeyLaps = ok);
    });
  }

  /// This week against the usual one, for the notice above START. Worked out
  /// once the runs are in, and again when the live scores land.
  engine.LoadFlag? _loadFlag;

  void _refreshLoad() {
    final runs = _runs, services = _services;
    if (runs == null || services == null) return;
    // A failed scores read is no scores: the notice then judges on minutes.
    var scores = const <engine.IdentityLane, engine.IdentityScore>{};
    try {
      scores = services.live?.identityScores() ?? scores;
    } catch (_) {}
    final ctx = PlanContext(
      runs: runs,
      scores: scores,
      now: services.now(),
      maxHr: services.maxHr.maxHr,
    );
    _loadFlag = ctx.loadCheck.flag;
    _planCtx = ctx;
    _refreshPaces();
  }

  PlanContext? _planCtx;
  BlockPlanController? _plans;

  /// Target paces from the runner's own runs (see `TargetPaces`), and the
  /// weather where they last ran, for the heat on a hand-picked preset.
  engine.TargetPaces? _paces;
  engine.WeatherRecord? _weatherNow;
  bool _weatherAsked = false;

  void _refreshPaces() {
    final services = _services;
    if (services == null) return;
    _paces = services.currentTargetPaces();
    final runs = _runs, w = services.weather;
    if (_weatherAsked || runs == null || w == null) return;
    final at = lastRunLocation(runs);
    if (at == null) return;
    _weatherAsked = true;
    w.currentAt(at.lat, at.lon).then((rec) {
      if (mounted && rec != null) setState(() => _weatherNow = rec);
    }, onError: (Object _) {});
  }

  /// The True Pace target of the hand-picked structured set (a VO2 set or
  /// tempo reps); null for any other run, a plan session (the plan has its
  /// own line), a goal or the event. No weather in it: the coach and the
  /// band compare it with the live True Pace, which has the heat out.
  engine.TargetPace? _presetTarget(AppServices services, AppSettings s) {
    final paces = _paces;
    if (paces == null ||
        s.lastMode != RecordMode.intervals ||
        s.goalRun ||
        s.eventRun ||
        _plannedToday(services, s) != null) {
      return null;
    }
    final id = services.pickedSession.templateId;
    final intensity = switch (id) {
      engine.SessionSpec.norwegian4x4Id ||
      '30-30s' ||
      '1-min-reps' ||
      'pyramid' => engine.PaceIntensity.vo2max,
      'tempo' => engine.PaceIntensity.tempo,
      _ => null,
    };
    return intensity == null ? null : paces[intensity];
  }

  /// The card's version of it, today's heat in. Heat is shown at its full
  /// size ("up to") because the set's length is not known here.
  engine.AdjustedPace? _presetPace(AppServices services, AppSettings s) {
    final pace = _presetTarget(services, s);
    if (pace == null) return null;
    return engine.TargetPaces.adjust(
      pace,
      tempC: _weatherNow?.tempC,
      dewPointC: _weatherNow?.dewPointC,
      zones: services.hrZones,
    );
  }

  /// "Work reps at 4:17/km (heat +9 s/km) · VO2 max, Daniels VDOT, from
  /// your 5K on Sat 12 Sep", or for a trail run the effort to go by.
  String? _paceLine(AppServices services, AppSettings s) {
    final paces = _paces;
    if (paces == null) return null;
    final a = _presetPace(services, s);
    if (a != null) {
      return TargetPaceText.sessionLine(
        a,
        s.units,
        verb: 'Work reps at',
        source: paces.sourceLine.isEmpty ? null : paces.sourceLine,
      );
    }
    final easy = paces[engine.PaceIntensity.easy];
    if (s.lastMode == RecordMode.trail &&
        !s.goalRun &&
        !s.eventRun &&
        easy != null &&
        _plannedToday(services, s) == null) {
      // Hills make pace the wrong guide on a trail: effort by zone, the flat
      // pace only as a reference.
      return '${engine.TargetPaces.effortLine(engine.PaceIntensity.easy, services.hrZones)}'
          ' on the climbs · flat easy pace ${Fmt.paceUnit(easy.trueSecPerKm, s.units)} or slower'
          '${easy.adopted ? ', moved by you' : ''}';
    }
    return null;
  }

  /// A plan made, swapped or ended while Start is open.
  void _onPlanChanged() {
    if (mounted) setState(_refreshLoad);
  }

  /// Back from the background (maybe on a new day, maybe after a run):
  /// History, the load check and the plan are read again.
  void _reloadRuns() {
    final services = _services;
    if (services == null) return;
    services.history.list().then((r) {
      if (mounted) {
        setState(() {
          _runs = r;
          _refreshLoad();
        });
      }
    }, onError: (_) {});
  }

  /// Set when the runner taps the Today card; cleared by any other pick
  /// (the card is selected only while its pick is still the one in force).
  bool _todayPicked = false;

  /// The plan's next session (today's, or the next one), or null with no
  /// plan, a finished one, or History not in yet.
  engine.BlockSessionState? _plannedNext(AppSettings s) {
    final ctx = _planCtx, services = _services;
    if (ctx == null || services == null) return null;
    final view = ctx.view(
      services.plans.plan,
      loadDismissed: LoadDismissal.dismissed(s, services.now()),
    );
    return view == null || view.finished ? null : view.next;
  }

  Widget? _todayCard(AppSettings s) {
    final next = _plannedNext(s);
    if (next == null) return null;
    final session = next.session;
    final apply = PlanStart.apply(session);
    final applied = apply(s);
    final now = _services!.now();
    // "Today" only on the planned day. An earlier or later suggested day is
    // just the plan's next session; a missed one is never offered.
    final today = engine.dateOnly(next.date) == engine.dateOnly(now);
    final later = engine.dateOnly(next.date).isAfter(engine.dateOnly(now));
    return StartTodayCard(
      title:
          '${today ? 'Today' : 'Next'}: ${session.name} · ${session.size}'
          '${later ? ' · ${engine.BlockResolver.dayName(next.date)}' : ''}',
      reason: session.reason,
      selected: _todayPicked && _samePick(applied, s),
      onTap: () {
        setState(() => _todayPicked = true);
        _setSettings(apply).then((_) => _syncProbe());
      },
    );
  }

  /// Voice coaching for this run. A plan session is coached against its own
  /// pace only on the planned day and while the pick is still that session.
  /// Today's plan session when it is the pick; null for any other run.
  engine.BlockSession? _plannedToday(AppServices services, AppSettings s) {
    final next = _plannedNext(s);
    if (next != null &&
        engine.dateOnly(next.date) == engine.dateOnly(services.now()) &&
        _samePick(PlanStart.apply(next.session)(s), s)) {
      return next.session;
    }
    return null;
  }

  /// The run screen's target band, shown with voice coaching on or off.
  CoachTarget? _coachTarget(AppServices services, AppSettings s) =>
      VoiceCoachPlan.target(
        planned: _plannedToday(services, s),
        vdot: _planCtx?.vdot,
        goalPaceSecPerKm: s.goalRun ? _goalAim(s) : null,
        sessionPaceSecPerKm: _presetTarget(services, s)?.trueSecPerKm,
        paces: _paces,
      );

  /// Today's session in the coach's own week (no plan in the app), when this
  /// run is it: a Free run on an easy or long day, the same built-in session on
  /// a quality day. A Free goal run on an easy or long day is selected too (a
  /// reversible product default: it is how the runner usually runs), but that
  /// is config only: the recorder ignores the template on a goal run until the
  /// RecordingSession follow-up. Null for any other run, or with a plan session
  /// today (the plan is the match then).
  CoachSession? _coachDay(
    AppServices services,
    AppSettings s,
    engine.BlockSession? planned,
  ) {
    final day = planned == null ? services.companion?.coachDayToday : null;
    if (day == null || s.eventRun) return null;
    return switch (day.type) {
      'easy' ||
      'long' => s.goalRun || s.lastMode == RecordMode.free ? day : null,
      'quality' =>
        !s.goalRun &&
                s.lastMode == RecordMode.intervals &&
                day.sessionId != null &&
                coachSlug(services.pickedSession.templateId) == day.sessionId
            ? day
            : null,
      _ => null,
    };
  }

  VoiceCoachConfig _voiceCoach(AppServices services, AppSettings s) {
    final planned = _plannedToday(services, s);
    // The coach's briefing, from what is already cached in memory (no network, no await at Start). For today's
    // plan session when its content fingerprint and session ref both match; with no plan, for today's coach-week
    // session when this run is it and the cached briefing carries the keys next-session gave for it.
    final companion = services.companion;
    final day = _coachDay(services, s, planned);
    final choice = companion == null
        ? BriefingChoice.none
        : planned != null
        ? companion.briefingChoice(
            sessionRef: companionSessionRef(planned),
            fingerprint: StartBriefing.fingerprintOf(planned, paces: _paces),
          )
        : day != null
        ? companion.briefingChoice(
            sessionRef: day.sessionRef,
            fingerprint: day.fingerprint,
          )
        : BriefingChoice.none;
    return VoiceCoachPlan.build(
      settings: s,
      zones: services.hrZones,
      planned: planned,
      warnedEasy:
          planned == null &&
          (identical(widget.preset, PlanStart.easyRun) || _madeEasy) &&
          _samePick(PlanStart.easyRun(s), s),
      vdot: _planCtx?.vdot,
      goalPaceSecPerKm: s.goalRun ? _goalAim(s) : null,
      sessionPaceSecPerKm: _presetTarget(services, s)?.trueSecPerKm,
      paces: _paces,
      briefingTemplate: choice.template,
      suppressBriefing: choice.suppress,
      coachDay: day == null
          ? null
          : CoachDayBriefing(
              minutes: day.minutes,
              distanceM: day.distanceM,
              reps: day.reps,
              sessionName: day.type == 'quality' ? day.name : null,
            ),
      // Health Supreme's brief (null until read, or when stale/absent: no guardrail, today's zones).
      brief: _briefNow,
      now: services.now(),
      // Today's recovery, not the coach day: a goal run on an easy coach day is not an easy run.
      coachDayEasy: !s.goalRun && day?.type == 'easy',
    );
  }

  Future<void> _setSettings(AppSettings Function(AppSettings) f) =>
      _services!.settings.update(f);

  /// Free, Trail and Goal runs can follow a route; the timed 5 km, Laps,
  /// intervals and tests cannot.
  bool _followable(AppSettings s) =>
      !s.eventRun &&
      (s.goalRun ||
          s.lastMode == RecordMode.free ||
          s.lastMode == RecordMode.trail);

  Future<void> _chooseRoute() async {
    final picked = await showFollowRouteSheet(
      _sheetContext,
      selectedId: _route?.id,
    );
    if (!mounted) return;
    // The sheet can import or delete routes even when nothing is picked: drop
    // a picked route that is no longer in the library.
    final routes = AppServices.of(context).routes.routes;
    setState(() {
      if (picked != null) {
        _route = picked;
      } else if (_route != null && !routes.any((r) => r.id == _route!.id)) {
        _route = null;
      }
    });
  }

  /// Starts the recorder and swaps to the recording screen. True when the
  /// run started. [hold] keeps the Ready screen's GO up for a beat first.
  Future<bool> _start({
    engine.SessionSpec? testSpec,
    RecordMode? testMode,
    Future<void>? hold,
  }) async {
    final services = AppServices.of(context);
    final s = services.settings.settings;
    setState(() {
      _starting = true;
      _error = null;
    });
    StartResult result;
    try {
      await services.recorder.setCues(s.cues);
      unawaited(services.mediaAudio.setPauseMusic(s.pauseMusicForCoaching));
      await services.recorder.setKmSplits(s.kmSplits);
      final checkIn = VoiceCoachPlan.checkIn(
        settings: s,
        zones: services.hrZones,
      );
      await services.recorder.setCheckIn(
        checkIn.metrics,
        checkIn.zoneBottomsBpm,
      );
      await services.recorder.setSpokenSummary(s.spokenSummary);
      await services.recorder.setVoiceCoach(_voiceCoach(services, s));
      services.recording.coachTarget = _coachTarget(services, s);
      final incline = _beltIncline(s, testMode: testMode);
      await services.recorder.setAutoPause(
        s.lastMode != RecordMode.treadmill && incline == null && s.autoPause,
      );
      if ((testMode ?? s.recordMode) == RecordMode.laps) {
        await services.recorder.setVolumeKeyLaps(
          s.volumeKeyLapFor(RecordMode.laps),
        );
      }
      // CONTRACT.md I1: the app expands the session; Kotlin runs it.
      // Fartlek is a Laps run carrying the fartlek session (plan §3.5).
      final mode = testMode ?? s.recordMode;
      final spec =
          testSpec?.toPigeon() ??
          switch (s.lastMode) {
            // K1: the event records as Intervals with its one 5 km step; its
            // name comes only from the flavour config. The LC1 builder sees
            // `templateId == parkrun` in this same spec (#59).
            // G3: every other goal is G1's one-step spec (goalDistance /
            // goalTime with the catalogue's name).
            _ when s.goalRun => s.goalSpec(kEventNames.parkrun)!.toPigeon(),
            RecordMode.intervals => services.pickedSession.toPigeon(),
            RecordMode.cooper => engine.SessionSpec.cooper.toPigeon(),
            RecordMode.laps ||
            RecordMode.free ||
            RecordMode.trail ||
            RecordMode.treadmill => null,
          };
      // LC1: the live compare's history, 150 ms or none; off until LV2.
      // PD2 (#84 review P1): the target raced is the one shown, so a tap
      // over to the other choice goes in too. K1: the event races its
      // course's board and PB when Start knows the course (#76).
      final courseKey = _courseKeyFor(s);
      final compare = debugLiveCompareAtStart
          ? await services.live?.build(
              mode: mode,
              spec: spec,
              courseKey: courseKey,
              preferAlternative:
                  s.goalRun &&
                  _targetGoal == _targetKeyOf(s, courseKey) &&
                  _targetSwapped,
              coachingMuted: !s.tipsSpoken,
            )
          // The compare is off, but a trail the runner knows still goes in (the
          // in-run ghost): trails alone, no boards, nothing said by the compare.
          : services.live?.trailsOnly(mode);
      // The runner's Start choice (Free and distance-goal runs only) rides in with the furthest run of
      // the month, so the voice follows it and the run file records it.
      final choice = testMode == null && s.coachChoiceAsked
          ? s.coachChoice
          : null;
      final chosen =
          services.live?.withCoachChoice(
            compare,
            choice,
            coachingMuted: !s.tipsSpoken,
          ) ??
          compare;
      // The active quest rides in too, for its in-run "quest done" (index rows only, 120 ms at most).
      final live = await withLiveQuest(
        chosen,
        mode: mode,
        quests: services.quests,
        history: services.history,
        now: services.now(),
      );
      if (!debugLiveCompareAtStart && kPerfDiagnostics) {
        // Timed for Settings → Diagnostics, result unused, Start not held.
        unawaited(
          services.live?.build(mode: mode, spec: spec, courseKey: courseKey),
        );
      }
      result = await services.recording.start(
        mode,
        spec,
        s.units,
        // No GPS compare on a belt: there is no pace to compare.
        liveContext: mode == RecordMode.treadmill || incline != null
            ? null
            : live,
        route: _followable(s) ? _route?.toFollowRoute() : null,
        treadmillInclinePct: incline,
      );
    } catch (e) {
      // A PlatformException must never strand the button in "starting".
      if (mounted) {
        setState(() {
          _starting = false;
          _error = 'Could not start recording. Try again.';
        });
      }
      return false;
    }
    if (!mounted) return false;
    setState(() => _starting = false);
    final err = result.error;
    if (err == null || err == StartError.alreadyRunning) {
      _presetKept = true;
      _pendingBefore = null;
      _runStarted = true;
      await hold;
      if (!mounted) return true;
      // Ready sits above this screen: both go, Home stays underneath.
      await Navigator.of(context)
          .pushNamedAndRemoveUntil(Routes.recording, (r) => r.isFirst);
      return true;
    }
    switch (err) {
      case StartError.noFinePermission:
      case StartError.approximateOnly:
      case StartError.notificationsDenied:
        final ok = await Navigator.of(context).pushNamed(Routes.permissions);
        if (ok == true && mounted) {
          return _start(testSpec: testSpec, testMode: testMode, hold: hold);
        }
      case StartError.locationOff:
        setState(
          () =>
              _error = 'Location is off on this phone. Turn it on, then start.',
        );
      case StartError.lowStorage:
        setState(
          () => _error = 'Not enough storage to record. Free some space first.',
        );
      case StartError.fgsNotAllowed:
        setState(
          () => _error =
              'Android would not let recording start. Keep the app open '
              'and try again.',
        );
      case StartError.noSuchJournal:
      case StartError.replayUnavailable:
      case StartError.startFailed:
      case StartError.resumeFailed:
        setState(() => _error = 'Could not start recording. Try again.');
      case StartError.unsupportedSession:
        setState(
          () => _error = 'This version cannot run that session. Pick another.',
        );
      case StartError.alreadyRunning:
        break;
    }
    return false;
  }

  /// The Ready screen for the picked run: the one START. It runs the
  /// countdown and calls [_start] at GO; the screen it sits on stays put
  /// when the runner backs out.
  Future<void> _openReady({
    engine.SessionSpec? testSpec,
    RecordMode? testMode,
  }) async {
    if (_readyOpen || !mounted) return;
    final services = AppServices.of(context);
    final s = services.settings.settings;
    // From Home the History read may still be in flight; Ready's last-run
    // line needs it.
    if (_runs == null) {
      try {
        final r = await services.history.list();
        if (mounted) _runs ??= r;
      } catch (_) {}
      if (!mounted) return;
    }
    final summary = _readySummary(s, testMode: testMode);
    _keepIntrosSeen();
    _readyOpen = true;
    _syncProbe(); // the GPS warm-up, so the fix is ready by GO
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReadyScreen(
          runType: summary.runType,
          typeColour: summary.ground,
          plan: summary.plan,
          target: summary.target,
          structure: summary.structure,
          structureLine: summary.structure == null
              ? null
              : SessionText.structure(summary.structure!),
          lastRun: summary.lastRun,
          route: _followable(s) ? _route : null,
          probe: _probeLive,
          requiresGps: s.goalRun,
          indoor: s.lastMode == RecordMode.treadmill,
          beltChoice: _beltAllowed(s, testMode: testMode) ? _onBelt : null,
          // Free and distance-goal runs: the voice follows the pick, made
          // on Ready (28-Oct: too easy to miss on the busy setup screen).
          // `_start` reads the saved choice at GO, as before.
          asksCoachChoice: testMode == null && s.coachChoiceAsked,
          // Only from Home: the picker is one step back otherwise.
          onChange: widget.readyFirst
              ? () {
                  _wantPicker = true;
                  Navigator.of(context).pop();
                }
              : null,
          onGo: (hold) =>
              _start(testSpec: testSpec, testMode: testMode, hold: hold),
        ),
      ),
    );
    _readyOpen = false;
    if (mounted) _onBelt.value = false; // each Ready visit asks again
    if (!mounted || _runStarted) return;
    // A link may have put a newer Start on top while Ready was open: this
    // one is no longer in front, and must not pop what covers it.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _syncProbe();
    if (_readyPending) {
      // Came from Home: backing out of Ready goes back to Home.
      setState(() => _readyPending = false);
      if (!_wantPicker && _error == null && mounted) {
        Navigator.of(context).maybePop();
      }
    }
  }

  /// "Last free run: 7.2 km · 5:10/km · 3 days ago" from History's newest
  /// run of that type; null when there is none or History is not in yet.
  String? _lastRunLine(AppSettings s, RecordMode mode, String word) {
    final runs = _runs;
    if (runs == null) return null;
    RunSummary? last;
    for (final r in runs) {
      if (r.mode != mode || r.distanceM < 100 || r.durationMs <= 0) continue;
      if (last == null || r.start.isAfter(last.start)) last = r;
    }
    if (last == null) return null;
    final pace = last.durationMs / 1000 / (last.distanceM / 1000);
    return 'Last $word run: ${Fmt.distance(last.distanceM, s.units)}'
        ' · ${Fmt.paceUnit(pace, s.units)}'
        ' · ${Fmt.ago(last.start, _services!.now())}';
  }

  /// What the Ready screen says: the run type, the plan in one line and
  /// today's target, from the same picks the label on the picker used.
  ({
    String runType,
    Color ground,
    String plan,
    String? target,
    engine.SessionSpec? structure,
    String? lastRun,
  })
  _readySummary(AppSettings s, {RecordMode? testMode}) {
    final services = AppServices.of(context);
    final mode = testMode ?? s.lastMode;
    final next = _plannedNext(s);
    final today =
        next != null &&
            _samePick(PlanStart.apply(next.session)(s), s) &&
            !s.goalRun
        ? next.session
        : null;
    final todayPlan = today == null
        ? null
        : '${today.name}'
              '${today.kind != engine.BlockKind.interval ? ' · ${today.size}' : ''}';
    final todayTarget = today == null
        ? _paceLine(services, s)
        : PlanText.targetLine(today, _planCtx?.vdot, s.units, paces: _paces);
    if (s.eventRun) {
      return (
        runType: '5 KM',
        ground: AuroraRunType.goal,
        plan: 'Timed from the start line',
        target: null,
        structure: null,
        lastRun: null,
      );
    }
    if (s.goalRun) {
      return (
        runType: 'GOAL RUN',
        ground: AuroraRunType.goal,
        plan: goalLabel(s),
        target: null,
        structure: null,
        lastRun: null,
      );
    }
    return switch (mode) {
      RecordMode.intervals => (
        runType: SessionChoice.isFartlek(s.sessionId) ? 'FARTLEK' : 'INTERVALS',
        ground: AuroraRunType.intervals,
        plan: todayPlan ?? services.pickedSession.name,
        target: todayTarget,
        structure: services.pickedSession,
        lastRun: null,
      ),
      RecordMode.laps => (
        runType: 'LAPS RUN',
        ground: AuroraRunType.laps,
        plan: todayPlan ?? 'Tap LAP at the end of each lap',
        target: todayTarget,
        structure: null,
        lastRun: null,
      ),
      RecordMode.treadmill => (
        runType: 'TREADMILL',
        ground: AuroraRunType.free,
        plan: 'Time and heart rate. Enter treadmill distance at finish.',
        target: null,
        structure: null,
        lastRun: _lastRunLine(s, RecordMode.treadmill, 'treadmill'),
      ),
      RecordMode.free => (
        runType: 'FREE RUN',
        ground: AuroraRunType.free,
        plan: todayPlan ?? 'Just run',
        target: todayTarget,
        structure: null,
        lastRun: _lastRunLine(s, RecordMode.free, 'free'),
      ),
      RecordMode.trail => (
        runType: 'TRAIL RUN',
        ground: AuroraRunType.trail,
        plan: todayPlan ?? 'Just run. Walking the climbs is fine.',
        target: todayTarget,
        structure: null,
        lastRun: _lastRunLine(s, RecordMode.trail, 'trail'),
      ),
      RecordMode.cooper => (
        runType: _pickedTest == 'bronco' ? 'BRONCO' : '12-MIN TEST',
        ground: AuroraRunType.tests,
        plan: _pickedTest == 'bronco'
            ? 'Five sets of 240 m, as fast as you can hold'
            : 'As far as you can in 12 minutes',
        target: null,
        structure: null,
        lastRun: null,
      ),
    };
  }

  /// The picked session as a watch workout, with the heart rate band in bpm
  /// from the runner's max HR. Null for a session with no steps (fartlek).
  engine.FitWorkout? _watchWorkout() => engine.FitWorkout.fromSession(
    AppServices.of(context).pickedSession,
    maxHr: _maxHr(),
  );

  int _maxHr() {
    final services = AppServices.of(context);
    return MaxHr.resolve(services.settings.settings, services.now()).maxHr;
  }

  /// The Intervals sheet (A8). Picking a card selects Intervals too; the
  /// back arrow changes nothing.
  Future<void> _openSheet() async {
    final services = AppServices.of(context);
    final r = await showIntervalsSheet(
      _sheetContext,
      currentId: services.settings.settings.sessionId,
    );
    if (!mounted || r == null) return;
    switch (r) {
      case PickSession(:final id):
        await services.settings.update(
          (x) => x.copyWith(
            lastMode: RecordMode.intervals,
            sessionId: id,
            goalRun: false,
          ),
        );
      case BuildCustom():
        await _build(null);
    }
  }

  /// Custom builder: a new template, or one pre-filled ("Save as custom").
  /// Saved templates are picked; SAVE & READY UP opens Ready.
  Future<void> _build(CustomSession? initial, {bool editing = false}) async {
    final services = AppServices.of(context);
    if (services.sessions.full && !editing) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You have 20 sessions. Delete one first.'),
        ),
      );
      return;
    }
    final r = await Navigator.of(context).push<BuilderResult>(
      MaterialPageRoute(
        builder: (_) => CustomBuilderScreen(
          initial:
              initial ?? CustomSession(id: services.sessions.newId(), name: ''),
        ),
      ),
    );
    if (!mounted || r == null) return;
    final stored = await services.sessions.save(r.session);
    await services.settings.update(
      (x) => x.copyWith(
        lastMode: RecordMode.intervals,
        sessionId: stored.templateId,
        goalRun: false,
      ),
    );
    if (r.start && mounted) await _openReady();
  }

  /// A goal's own pace (its target time over its distance), for Today's
  /// target; null without a target, which falls back to the recent pace.
  double? _goalAim(AppSettings s) {
    final spec = s.goalSpec(kEventNames.parkrun);
    final live = AppServices.of(context).live;
    if (spec == null || live == null) return null;
    final t = live.targetFor(spec.toPigeon(), courseKey: _courseKeyFor(s));
    final m = t?.liveDistanceM, ms = t?.liveTargetMs;
    return m == null || ms == null || m <= 0 ? null : ms / m;
  }

  /// PD2: "Target 24:30 (predicted)" under the goal card (A10.10), from
  /// the last prepare (pure, no I/O); nothing without a target. When the
  /// event has a prediction and a fresh PB, tapping swaps between them.
  Widget _targetLine(AppSettings s, RunSoloTokens t) {
    final spec = s.goalSpec(kEventNames.parkrun);
    final live = AppServices.of(context).live;
    if (spec == null || live == null) return const SizedBox.shrink();
    final courseKey = _courseKeyFor(s);
    final key = _targetKeyOf(s, courseKey);
    if (_targetGoal != key) {
      _targetGoal = key;
      _targetSwapped = false;
    }
    final first = live.targetFor(spec.toPigeon(), courseKey: courseKey);
    if (first == null) return const SizedBox.shrink();
    final alt = first.alternative;
    final shown = _targetSwapped && alt != null ? alt : first;
    final other = identical(shown, first) ? alt : first;
    return Padding(
      padding: const EdgeInsets.only(top: Space.x8),
      child: Semantics(
        button: other != null,
        hint: other == null ? null : 'Switches to ${other.line}',
        child: InkWell(
          key: const ValueKey('start-target'),
          onTap: other == null
              ? null
              : () => setState(() => _targetSwapped = !_targetSwapped),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: other == null ? 0 : 48),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    shown.line,
                    style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                  ),
                ),
                if (other != null)
                  Text(
                    other.predicted ? 'Use predicted ›' : 'Use your PB ›',
                    style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The first-run card for the picked type, or null once it has been seen
  /// or History holds a run of it (29-Sep field test: "as you do a run type for the first
  /// time there should be a quick splash that says how you do that run").
  Widget? _firstRunIntro({required bool goal, required RecordMode mode}) {
    final runs = _runs;
    if (runs == null) return null;
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final isGoalRun = runs.any(
      (r) =>
          r.spec?.isGoal == true ||
          r.spec?.templateId == engine.SessionSpec.parkrunId,
    );
    // The first field is the stored "seen" key: it stays put when the title
    // is reworded.
    final (String, String, Color, List<String>)? spec;
    if (goal) {
      spec = isGoalRun
          ? null
          : (
              'goal',
              'FIRST GOAL RUN',
              t.typeGoal,
              const [
                'Pick a distance or time goal below.',
                'Tap START. The screen counts down what is left and calls '
                    'out your estimated finish.',
                'The recording keeps going after the goal - cool down, '
                    'then hold STOP.',
              ],
            );
    } else {
      switch (mode) {
        case RecordMode.intervals:
          final has = runs.any(
            (r) => r.mode == RecordMode.intervals && r.spec?.isGoal != true,
          );
          spec = has
              ? null
              : (
                  'intervals',
                  'FIRST INTERVALS RUN',
                  t.typeIntervals,
                  const [
                    'Warm up, then tap BEGIN REPS.',
                    'Run each work rep hard; jog or walk each recovery. '
                        'The screen and voice count you through.',
                    'After the last rep, cool down and hold STOP.',
                  ],
                );
        case RecordMode.laps:
          final has = runs.any(
            (r) =>
                r.mode == RecordMode.laps &&
                r.spec?.templateId != engine.SessionSpec.broncoId,
          );
          spec = has
              ? null
              : (
                  'laps',
                  'FIRST LAPS RUN',
                  t.typeLaps,
                  const [
                    'Tap START and run.',
                    'Tap LAP each time you finish a lap or interval.',
                    'Hold STOP when done - you get a lap table, not a '
                        'verdict.',
                  ],
                );
        case RecordMode.cooper:
          final bronco = _pickedTest == 'bronco';
          final has = bronco
              ? runs.any(
                  (r) => r.spec?.templateId == engine.SessionSpec.broncoId,
                )
              : runs.any((r) => r.mode == RecordMode.cooper);
          spec = has
              ? null
              : bronco
              ? (
                  'bronco',
                  'FIRST BRONCO',
                  t.typeTests,
                  const [
                    'Five sets of 240 m, as fast as you can hold.',
                    'Tap LAP at the end of every set; the fifth tap ends '
                        'the test.',
                    'Your total time is the result.',
                  ],
                )
              : (
                  'cooper',
                  'FIRST 12-MINUTE TEST',
                  t.typeTests,
                  const [
                    'Warm up first.',
                    'Tap BEGIN TEST and run as far as you can in '
                        '12 minutes.',
                    'Walk to cool down - your VO2 estimate comes from the '
                        '12-minute distance.',
                  ],
                );
        case RecordMode.trail:
          final has = runs.any((r) => r.mode == RecordMode.trail);
          spec = has
              ? null
              : (
                  'trail',
                  'FIRST TRAIL RUN',
                  t.typeTrail,
                  const [
                    'Tap START and go. Walking the climbs is fine.',
                    'Auto-pause waits for 10 seconds of standing still, so '
                        'a slow hike never pauses it.',
                    'Hold STOP when you are done. There is no pace verdict '
                        'for trail runs yet.',
                  ],
                );
        case RecordMode.treadmill:
          return null;
        case RecordMode.free:
          final has = runs.any((r) => r.mode == RecordMode.free);
          spec = has
              ? null
              : (
                  'free',
                  'FIRST FREE RUN',
                  t.typeFree,
                  const [
                    'Tap START and run.',
                    'Time, distance, pace and heart rate stay on screen.',
                    'Hold STOP when you are done.',
                  ],
                );
      }
    }
    if (spec == null) return null;
    final (key, title, color, steps) = spec;
    final seen = AppServices.of(context).settings.settings.introsShown;
    if (seen.contains(key) && !_introsUp.contains(key)) return null;
    _introsUp.add(key);
    return _FirstRunCard(title: title, color: color, steps: steps);
  }

  /// "Course: Albert Park · Change ›" (A10.10), once History knows a
  /// course; "Course: somewhere new" when none is within 150 m.
  Widget _courseRow(RunSoloTokens t) {
    final runs = _runs;
    final services = AppServices.of(context);
    if (runs == null) return const SizedBox.shrink();
    final labels = CourseLabels(runs, services.courseNames);
    if (labels.courseIds.isEmpty) return const SizedBox.shrink();
    final course = _course;
    return InkWell(
      key: const ValueKey('start-course'),
      onTap: () => _pickCourse(labels),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Text(
                course == null
                    ? (_gpsReady || _coursePicked
                          ? 'Course: somewhere new'
                          : 'Course: found once GPS is ready')
                    : 'Course: ${labels.labelOf(course)}',
                style: RunSoloType.body17.copyWith(color: t.inkPrimary),
              ),
            ),
            Text(
              'Change ›',
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    _themed = context;
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final text = Theme.of(context).textTheme;
    final services = AppServices.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        services.settings,
        services.sessions,
        services.routes,
      ]),
      builder: (context, _) {
        // From Home: Ready opens at once; never show the picker behind it.
        if (_readyPending) return const Scaffold(body: SizedBox.shrink());
        final s = services.settings.settings;
        final mode = s.lastMode;
        final goal = s.goalRun;
        final preset = !goal && mode == RecordMode.intervals;
        Future<void> set(AppSettings Function(AppSettings) f) =>
            services.settings.update(f);
        return Scaffold(
          appBar: const RunAppBar(title: 'SET UP'),
          body: SafeArea(
            child: _ScrollFade(
              child: ListView(
                // Build the longer Aurora choices and the settings below them
                // together. The old lazy list did not build the course target and
                // health note until the runner scrolled.
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.screenGutter,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: Space.x12),
                        // Shrunk, never wrapped: the grid below must fit above
                        // START on a 360 x 640 phone.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'WHAT ARE YOU RUNNING?',
                            maxLines: 1,
                            softWrap: false,
                            style: RunSoloType.pageHeadline.copyWith(
                              color: t.inkPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: Space.x12),
                        if (_todayCard(s) case final today?) ...[
                          today,
                          const SizedBox(height: Space.x8),
                        ],
                        ModeChipRow(
                          auroraList: true,
                          selected: mode,
                          session: services.pickedSession,
                          goal: goal,
                          goalLabel: goalLabel(s),
                          onGoal: () =>
                              set((x) => x.copyWith(goalRun: true))
                                  .then((_) => _syncProbe()),
                          onSelect: (m) => m == RecordMode.intervals
                              ? _openSheet()
                              : set(
                                  (x) =>
                                      x.copyWith(lastMode: m, goalRun: false),
                                ).then((_) => _syncProbe()),
                          testsSelected: !goal && mode == RecordMode.cooper,
                          testsLabel: _pickedTest == 'bronco'
                              ? 'Bronco'
                              : '12-minute test',
                          onTests: () => set(
                            (x) => x.copyWith(
                              lastMode: RecordMode.cooper,
                              goalRun: false,
                            ),
                          ).then((_) => _syncProbe()),
                        ),
                        const SizedBox(height: Space.x16),
                        if (_followable(s)) ...[
                          FollowRouteRow(
                            route: _route,
                            units: s.units,
                            savedCount: services.routes.routes.length,
                            accent: mode == RecordMode.trail && !goal
                                ? t.typeTrail
                                : null,
                            onChoose: _chooseRoute,
                            onClear: () => setState(() => _route = null),
                          ),
                          const SizedBox(height: Space.x16),
                        ],
                        const SizedBox(height: Space.x8),
                        // 29-Sep field test: the first time a run type is
                        // picked, say exactly how it runs. Gone once History
                        // has a run of the type.
                        if (_firstRunIntro(goal: goal, mode: mode)
                            case final intro?) ...[
                          intro,
                          const SizedBox(height: Space.x24),
                        ],
                        if (goal) ...[
                          GoalPicker(
                            settings: s,
                            onPick: (id) => set((x) => x.copyWith(goalId: id)),
                            onCustom: ({metres, seconds}) => set(
                              (x) => x.copyWith(
                                goalCustomMetres: metres,
                                goalCustomSeconds: seconds,
                              ),
                            ),
                          ),
                          const SizedBox(height: Space.x16),
                          Text(
                            s.eventRun
                                ? '${kEventNames.parkrun} · 5 km, timed from START. '
                                      'Stand on the start line, then tap START.'
                                : '${goalLabel(s)}, timed from START. After the '
                                      'goal the recording keeps going until you stop.',
                            key: const ValueKey('event-card'),
                            style: text.bodyMedium?.copyWith(
                              color: t.inkSecondary,
                            ),
                          ),
                          _targetLine(s, t),
                          const SizedBox(height: Space.x16),
                          _Toggle(
                            label: 'Voice cues',
                            value: s.cues,
                            onChanged: (v) => set((x) => x.copyWith(cues: v)),
                          ),
                        ] else if (preset) ...[
                          _SessionCard(
                            spec: services.pickedSession,
                            settings: s,
                            onChange: _openSheet,
                            onEdit: set,
                            // A custom template edits in place (same id); a preset
                            // becomes a new template pre-filled from its edits.
                            onSendToWatch: _watchWorkout() == null
                                ? null
                                : () => showWatchWorkoutSheet(
                                    context,
                                    workout: _watchWorkout()!,
                                    maxHr: _maxHr(),
                                  ),
                            onSaveAsCustom: () => _build(
                              services.sessions.byTemplateId(s.sessionId) ??
                                  SessionChoice.asCustom(
                                    services.pickedSession,
                                    services.sessions.newId(),
                                  ),
                              editing:
                                  services.sessions.byTemplateId(s.sessionId) !=
                                  null,
                            ),
                          ),
                          const SizedBox(height: Space.x16),
                          _Toggle(
                            label: 'Voice cues',
                            value: s.cues,
                            onChanged: (v) => set((x) => x.copyWith(cues: v)),
                          ),
                          _Toggle(
                            label: 'Haptic cues',
                            value: s.haptics,
                            onChanged: (v) =>
                                set((x) => x.copyWith(haptics: v)),
                          ),
                        ] else if (mode == RecordMode.laps) ...[
                          Text(
                            'Tap LAP at each interval. No timer phases, no cues; '
                            'you get a lap table, not a verdict.',
                            style: text.bodyMedium?.copyWith(
                              color: t.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: Space.x16),
                          _Toggle(
                            label: 'Volume-key lap',
                            value:
                                _volumeKeyLaps &&
                                s.volumeKeyLapFor(RecordMode.laps),
                            onChanged: _volumeKeyLaps
                                ? (v) => set((x) => x.copyWith(volumeKeyLap: v))
                                : null,
                          ),
                          if (!_volumeKeyLaps)
                            Text(
                              kVolumeKeyToggleReason,
                              style: RunSoloType.label13.copyWith(
                                color: t.inkSecondary,
                              ),
                            ),
                        ] else if (mode == RecordMode.cooper) ...[
                          // Tests are a run type alongside the others (founder
                          // 28-Sep): pick the test, read how it runs, START it.
                          // The health note stays on screen before every start,
                          // which is what the old pre-test sheet enforced.
                          Row(
                            children: [
                              Expanded(
                                child: _TestChoiceCard(
                                  key: const ValueKey('pick-cooper'),
                                  title: '12-MINUTE',
                                  subtitle: 'VO2 max estimate',
                                  selected: _pickedTest == 'cooper',
                                  onTap: () =>
                                      setState(() => _pickedTest = 'cooper'),
                                ),
                              ),
                              const SizedBox(width: Space.x8),
                              Expanded(
                                child: _TestChoiceCard(
                                  key: const ValueKey('pick-bronco'),
                                  title: 'BRONCO',
                                  subtitle: '5 sets of 240 m',
                                  selected: _pickedTest == 'bronco',
                                  onTap: () =>
                                      setState(() => _pickedTest = 'bronco'),
                                ),
                              ),
                            ],
                          ),
                          for (final l
                              in _pickedTest == 'bronco'
                                  ? _broncoTestLines
                                  : _cooperTestLines) ...[
                            const SizedBox(height: Space.x12),
                            Text(
                              l,
                              style: text.bodyMedium?.copyWith(
                                color: t.inkSecondary,
                              ),
                            ),
                          ],
                        ] else ...[
                          Text(
                            'Free run: time, distance, pace and heart rate. No laps. '
                            'Pause and hold-to-stop as usual.',
                            style: text.bodyMedium?.copyWith(
                              color: t.inkSecondary,
                            ),
                          ),
                        ],
                        if (widget.note != null)
                          Padding(
                            padding: const EdgeInsets.only(top: Space.x16),
                            child: Text(
                              widget.note!,
                              key: const ValueKey('start-link-note'),
                              style: RunSoloType.body15.copyWith(
                                color: t.inkPrimary,
                              ),
                            ),
                          ),
                        // Every run type: low recovery matters most before a hard
                        // session. The swap is offered unless the pick is already
                        // a plain free run.
                        FutureBuilder<HsBrief?>(
                          future: _brief,
                          builder: (context, brief) => RebuildAtMidnight(
                            now: services.now,
                            builder: (_) => RecoveryProposalLine(
                              brief: brief.data,
                              now: services.now(),
                              onEasy: s.goalRun || mode != RecordMode.free
                                  ? () {
                                      _madeEasy = true;
                                      services.settings
                                          .update(PlanStart.easyRun)
                                          .then((_) => _syncProbe());
                                    }
                                  : null,
                            ),
                          ),
                        ),
                        if (goal ||
                            mode == RecordMode.free ||
                            mode == RecordMode.trail)
                          TodayTargetLine(
                            weather: services.weather,
                            runs: _runs,
                            units: s.units,
                            now: services.now,
                            aimTruePaceSecPerKm: goal ? _goalAim(s) : null,
                          ),
                        const SizedBox(height: Space.x16),
                        Row(
                          children: [
                            if (HostCaps.strapPairing) ...[
                              LaneIcon(
                                LaneIcons.heart,
                                size: 16,
                                color: t.hrZone,
                              ),
                              const SizedBox(width: Space.x8),
                              Text(
                                s.strap == null
                                    ? 'No strap'
                                    : 'Strap: ${s.strap!.label}',
                                style: RunSoloType.body15.copyWith(
                                  color: s.strap == null
                                      ? t.inkSecondary
                                      : t.inkPrimary,
                                ),
                              ),
                            ],
                            const Spacer(),
                            StatusPill(
                              label: s.units == Units.km ? 'KM' : 'MI',
                              tone: PillTone.ok,
                            ),
                          ],
                        ),
                        const SizedBox(height: Space.x16),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Pinned: the primary action stays on screen at 360 x 800 however
          // long the options above get; the options scroll behind it.
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.screenGutter,
                Space.x12,
                Space.screenGutter,
                Space.x24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // A10.10 / #76 review: the course sits with the GPS line
                  // it comes from, pinned above START, so a short phone
                  // sees what the run will race.
                  if (s.eventRun) _courseRow(t),
                  // A10.10, #53 review P2: the GPS gate's reason sits right
                  // above START, so a greyed START on a short phone always
                  // says why (distance counts from the first fix, so an
                  // early START would end past the line).
                  if (goal)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x12),
                      child: Text(
                        _gpsReady
                            ? 'GPS ready · ${_probe!.accuracyM!.round()} m'
                            : s.eventRun
                            ? 'Waiting for GPS. START waits for a fix at the '
                                  'start line.'
                            : 'Waiting for GPS. START waits for a fix.',
                        key: const ValueKey('event-gps'),
                        style: RunSoloType.label13.copyWith(
                          color: _gpsReady ? t.inkSecondary : t.semWarn,
                        ),
                      ),
                    ),
                  if (_loadFlag != null &&
                      !LoadDismissal.dismissed(s, _services!.now()))
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x12),
                      child: StartLoadLine(flag: _loadFlag!),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x12),
                      child: Text(
                        _error!,
                        style: text.labelLarge?.copyWith(color: t.semDanger),
                      ),
                    ),
                  // Stays a FilledButton: tests read its onPressed by key.
                  FilledButton(
                    key: const ValueKey('start-ready-up'),
                    // The test always goes through its health note first.
                    // Only Ready gates on GPS (goal and event runs); this
                    // button is always on.
                    onPressed: _starting
                        ? null
                        : mode == RecordMode.cooper && _pickedTest == 'bronco'
                        ? () => _openReady(
                            testSpec: engine.SessionSpec.bronco,
                            testMode: RecordMode.laps,
                          )
                        : _openReady,
                    // The only START is on the Ready screen (Ricki, 10-Oct).
                    child: const CapsText('READY UP ›'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Fades the bottom edge of a scrolling body into the page, so content cut
/// by the pinned READY UP bar reads as "scroll for more", not as a clipping
/// bug (ui review 24-Oct #13).
class _ScrollFade extends StatelessWidget {
  const _ScrollFade({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Stack(
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 32,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [t.bgBase.withValues(alpha: 0), t.bgBase],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final bool value;

  /// Null disables the switch.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: RunSoloType.body17.copyWith(color: t.inkPrimary),
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// The picked session on Start (design brief A8): name + Change, glyph,
/// the preset's editable steppers (reps and recovery only, D2), the
/// warm-up caption and "Save as custom". Custom templates and fartlek show
/// their structure; a custom template is edited in the builder.
class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.spec,
    required this.settings,
    required this.onChange,
    required this.onEdit,
    required this.onSaveAsCustom,
    required this.onSendToWatch,
  });

  final engine.SessionSpec spec;
  final AppSettings settings;
  final VoidCallback onChange;
  final Future<void> Function(AppSettings Function(AppSettings)) onEdit;
  final VoidCallback onSaveAsCustom;

  /// Null when the session has nothing a watch can run (fartlek).
  final VoidCallback? onSendToWatch;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final preset = engine.SessionCatalogue.byId(spec.templateId);
    final fartlek = spec.templateId == engine.SessionSpec.fartlekId;
    final rec = spec.steps.where((s) => !s.isWork).firstOrNull;
    final reps = spec.repCount;
    final canSaveAsCustom =
        !fartlek && SessionChoice.asCustom(spec, 'x') != null;

    Future<void> edit({int? reps, engine.SessionStep? recovery}) {
      final p = preset!;
      if (p.id == engine.SessionSpec.norwegian4x4Id) {
        return onEdit(
          (x) => x.copyWith(
            reps: reps == null ? null : PresetRules.clampReps(reps),
            recoverySeconds: recovery == null
                ? null
                : PresetRules.clampRecovery(recovery.value),
          ),
        );
      }
      return onEdit((x) {
        final old = x.presetEdits[p.id];
        final next = PresetEdit(
          reps: reps ?? old?.reps,
          recovery: recovery ?? old?.recovery,
        );
        return x.copyWith(presetEdits: {...x.presetEdits, p.id: next});
      });
    }

    final children = <Widget>[
      Row(
        children: [
          Expanded(
            child: Text(
              spec.name.toUpperCase(),
              key: const ValueKey('session-name'),
              style: RunSoloType.title28.copyWith(color: t.inkPrimary),
            ),
          ),
          TextButton(
            key: const ValueKey('session-change'),
            style: TextButton.styleFrom(minimumSize: const Size(56, 56)),
            onPressed: onChange,
            child: Text(
              'Change ›',
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ),
        ],
      ),
      if (!fartlek) ...[
        StructureGlyph(spec: spec, height: 20),
        const SizedBox(height: Space.x8),
      ],
      Text(
        SessionText.structure(spec),
        style: RunSoloType.body15.copyWith(color: t.inkSecondary),
      ),
    ];

    if (preset != null && preset.repsEditable) {
      children.add(
        ValueStepper(
          label: 'Reps',
          value: '$reps',
          onMinus: reps > preset.minReps! ? () => edit(reps: reps - 1) : null,
          onPlus: reps < preset.maxReps! ? () => edit(reps: reps + 1) : null,
        ),
      );
    }
    if (preset != null && preset.recoveryEditable && rec != null) {
      final distance = rec.target == engine.TargetKind.distance;
      final range = distance
          ? preset.recoveryDistanceRange
          : preset.recoveryRange;
      if (preset.recoveryRange != null &&
          preset.recoveryDistanceRange != null) {
        // 8 × 400 m: recovery by metres or minutes (plan §3.1).
        children.add(
          _Choice(
            label: 'Recovery by',
            left: 'Distance',
            right: 'Time',
            leftSelected: distance,
            onLeft: () => edit(
              recovery: engine.SessionStep.recoveryDistance(200, rep: 1),
            ),
            onRight: () =>
                edit(recovery: engine.SessionStep.recovery(90, rep: 1)),
          ),
        );
      }
      if (range != null) {
        final step = distance
            ? SessionRules.distanceStep
            : SessionRules.timeStep;
        engine.SessionStep withValue(int v) => distance
            ? engine.SessionStep.recoveryDistance(v, rep: 1, style: rec.style)
            : engine.SessionStep.recovery(v, rep: 1, style: rec.style);
        children.add(
          ValueStepper(
            label: 'Recovery',
            value: SessionText.target(rec),
            onMinus: rec.value > range.$1
                ? () => edit(
                    recovery: withValue(
                      (rec.value - step).clamp(range.$1, range.$2),
                    ),
                  )
                : null,
            onPlus: rec.value < range.$2
                ? () => edit(
                    recovery: withValue(
                      (rec.value + step).clamp(range.$1, range.$2),
                    ),
                  )
                : null,
          ),
        );
      }
    }

    children.add(const SizedBox(height: Space.x8));
    children.add(
      Text(
        fartlek
            ? 'Press LAP at the start and end of each surge. You get a '
                  'surge summary, not a verdict.'
            : spec.warmupSeconds == null
            ? 'Warm-up: open. Tap BEGIN REPS when you are ready.'
            : spec.warmupSeconds == 0
            ? 'No warm-up. The clock starts when you tap Start.'
            : 'Warm-up: ${SessionText.clock(spec.warmupSeconds!)}, then the '
                  'reps start on their own.',
        style: RunSoloType.body15.copyWith(color: t.inkSecondary),
      ),
    );
    if (SessionChoice.needsGps(spec)) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: Space.x8),
          child: Text(
            'Distance reps need GPS. BEGIN REPS waits for a fix.',
            key: const ValueKey('session-gps-note'),
            style: RunSoloType.label13.copyWith(color: t.semWarn),
          ),
        ),
      );
    }
    if (canSaveAsCustom) {
      children.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('session-save-custom'),
            style: TextButton.styleFrom(
              minimumSize: const Size(56, 48),
              padding: EdgeInsets.zero,
            ),
            onPressed: onSaveAsCustom,
            child: Text(
              preset != null
                  ? 'Anything else: Save as custom ›'
                  : 'Edit in the builder ›',
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ),
        ),
      );
    }
    if (onSendToWatch != null) {
      children.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('session-send-watch'),
            style: TextButton.styleFrom(
              minimumSize: const Size(56, 48),
              padding: EdgeInsets.zero,
            ),
            onPressed: onSendToWatch,
            child: Text(
              'Send to watch ›',
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.left,
    required this.right,
    required this.leftSelected,
    required this.onLeft,
    required this.onRight,
  });
  final String label;
  final String left;
  final String right;
  final bool leftSelected;
  final VoidCallback onLeft;
  final VoidCallback onRight;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    Widget seg(String text, bool selected, VoidCallback onTap) => Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          key: ValueKey('choice-$text'),
          borderRadius: SupremeTheme.pill(context, Radii.chip),
          onTap: selected ? null : onTap,
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? t.inkPrimary : t.bgRaised,
              borderRadius: SupremeTheme.pill(context, Radii.chip),
              border: onLedger(t) ? null : Border.all(color: t.lineHair),
            ),
            child: Text(
              text,
              style: RunSoloType.label13.copyWith(
                fontSize: 15,
                color: selected ? t.bgBase : t.inkPrimary,
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: Space.x12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x8),
          Row(
            children: [
              seg(left, leftSelected, onLeft),
              const SizedBox(width: Space.x8),
              seg(right, !leftSelected, onRight),
            ],
          ),
        ],
      ),
    );
  }
}

/// Cooper instructions + health note, inline since tests became a run type
/// (founder 28-Sep); previously the A5 pre-test sheet.
const List<String> _cooperTestLines = [
  'Run as far as you can in 12 minutes on flat ground.',
  'Warm up first. A voice update each minute from 2:00.',
  'No LAP while the test runs. You get a VO2 max estimate.',
  'Healthy and used to hard running? If unsure, check with a doctor.',
  'Estimate. Not a medical measurement.',
];

/// Bronco (manual sets, founder 28-Sep): his one ask was clear
/// instructions, so they sit inline before the start.
const List<String> _broncoTestLines = [
  '5 sets of 240 m shuttles. One set: 20 m out and back, 40 m out and '
      'back, 60 m out and back.',
  'Mark out 20 m on a pitch or field first. Warm up before you start.',
  'The clock runs the whole test. Tap LAP at the end of each set - 5 '
      'taps, all out.',
  'After set 5 the test pauses itself. SAVE keeps your total time and a '
      'split per set.',
  'Time only. The 12-minute test stays the fitness measure.',
];

/// One test pick in the TESTS run type: 96 dp card, ink.secondary border,
/// 2 px ink.primary when picked (same language as the mode chips).
class _TestChoiceCard extends StatelessWidget {
  const _TestChoiceCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final stroke = SupremeTheme.maybeOf(context) != null
        ? SupremeTheme.edgeWidth(context, picked: selected)
        : selected || onLedger(t)
        ? 2.0
        : 1.0;
    return Semantics(
      button: true,
      selected: selected,
      label: '$title test',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: SupremeTheme.card(context, Radii.button),
        child: Container(
          height: tileHeight(context, 96),
          padding: EdgeInsets.symmetric(horizontal: Space.x16 + 2 - stroke),
          decoration: BoxDecoration(
            color: t.bgRaised,
            borderRadius: SupremeTheme.card(context, Radii.button),
            border: Border.all(
              color: selected
                  ? t.inkPrimary
                  : SupremeTheme.edge(
                      context,
                      onLedger(t) ? Colors.transparent : t.inkSecondary,
                    ),
              width: stroke,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: RunSoloType.title28.copyWith(color: t.inkPrimary),
              ),
              Text(
                subtitle,
                style: RunSoloType.label13.copyWith(color: t.inkSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first-run instructions card (29-Sep): the type's colour, its name,
/// and numbered how-it-runs steps. Shows on one visit to the setup screen,
/// and never once History holds a run of the type.
class _FirstRunCard extends StatelessWidget {
  const _FirstRunCard({
    required this.title,
    required this.color,
    required this.steps,
  });
  final String title;
  final Color color;
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      decoration: BoxDecoration(
        color: t.bgRaised,
        borderRadius: SupremeTheme.card(context, Radii.card),
        border: SupremeTheme.cardBorder(context),
      ),
      padding: const EdgeInsets.all(Space.x16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            key: const ValueKey('first-run-intro'),
            style: RunSoloType.heading19.copyWith(color: color),
          ),
          const SizedBox(height: Space.x8),
          for (var i = 0; i < steps.length; i++) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}. ',
                  style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                ),
                Expanded(
                  child: Text(
                    steps[i],
                    style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                  ),
                ),
              ],
            ),
            if (i < steps.length - 1) const SizedBox(height: Space.x4),
          ],
        ],
      ),
    );
  }
}
