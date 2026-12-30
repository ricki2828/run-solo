import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/event_names.dart';
import '../app/format.dart';
import '../app/routes.dart';
import '../app/services.dart';
import '../map/map_surface.dart';
import '../map/route_builder.dart';
import '../platform/gateway.dart';
import '../platform/host_caps.dart';
import '../state/courses.dart';
import '../state/history_store.dart';
import '../state/max_hr.dart' show MaxHrSource;
import '../state/send_runs.dart';
import '../state/zone_histogram.dart' show dominantZoneOf;
import '../theme/hero_colour.dart';
import '../theme/supreme.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../widgets/activity_map.dart' show routeHasShape, routeIsFlat;
import 'course_board_screen.dart' show showOfficialTimeSheet;
import '../widgets/after_run_reveal.dart';
import '../widgets/chrome.dart';
import '../widgets/coaching.dart';
import '../widgets/count_up_text.dart';
import '../widgets/easy_drift_card.dart';
import '../widgets/how_hard_card.dart';
import '../widgets/elevation_profile.dart';
import '../widgets/followed_route_line.dart';
import '../widgets/hold_button.dart';
import '../widgets/rep_bars.dart';
import '../widgets/strain_chip.dart';
import '../widgets/synthesis_lines.dart';
import '../widgets/splits_bars.dart';
import '../widgets/time_in_zone.dart';
import '../widgets/section_card.dart';
import '../widgets/run_type_color.dart';
import '../widgets/trail_runs_section.dart';
import '../widgets/true_pace_breakdown.dart';
import '../widgets/unit_splits.dart';
import '../widgets/weather_chip.dart';
import '../widgets/where_when_line.dart';
import '../share/share_card.dart';
import '../share/share_card_sheet.dart';
import 'cooper_suggest_card.dart';
import 'send_sheet.dart';
import 'settings_screen.dart' show zonesSourceLine;
import 'verdict_screen.dart';

/// Run detail (design brief §4.7, addendum A4): header, post-run map, rep /
/// recovery tables (4x4), lap table (Laps), splits (Free), HR time in zone,
/// fix laps, delete (2 s hold). Weather chip is Phase 3 and not rendered.
class RunDetailScreen extends StatefulWidget {
  const RunDetailScreen({super.key, required this.runId});
  final String runId;

  @override
  State<RunDetailScreen> createState() => _RunDetailScreenState();
}

class _RunDetailScreenState extends State<RunDetailScreen> {
  Future<RunDetail?>? _load;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load ??= AppServices.of(context).history.load(widget.runId);
  }

  Future<void> _delete(RunDetail d) async {
    final services = AppServices.of(context);
    await services.deleteRun(d.summary);
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    // A pushed route sits outside the tab shell's Ledger theme.
    return Theme(
      data: ledgerTheme(Theme.of(context)),
      child: Builder(builder: _screen),
    );
  }

  Widget _screen(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return FutureBuilder<RunDetail?>(
      future: _load,
      builder: (context, snap) {
        if (!snap.hasData && snap.connectionState != ConnectionState.done) {
          return const Scaffold(appBar: RunAppBar(title: 'RUN'));
        }
        final d = snap.data;
        if (d == null) {
          return Scaffold(
            appBar: const RunAppBar(title: 'RUN'),
            body: Padding(
              padding: const EdgeInsets.all(Space.screenGutter),
              child: Text(
                'File missing. This run is listed but its file is gone.',
                style: RunSoloType.body17.copyWith(color: t.semWarn),
              ),
            ),
          );
        }
        return Scaffold(
          // The heading below already names the run; the bar just says where we are.
          appBar: const RunAppBar(title: 'RUN'),
          body: SafeArea(
            child: RunDetailBody(
              detail: d,
              suggest: CooperSuggestCard(
                detail: d,
                padding: const EdgeInsets.only(bottom: Space.x16),
                onSaved: () => setState(() {
                  _load = AppServices.of(context).history.load(widget.runId);
                }),
              ),
              onFixLaps: d.summary.isFourByFour
                  ? () async {
                      await Navigator.of(context)
                          .pushNamed(Routes.fixLaps, arguments: d.run.id);
                      if (mounted) {
                        setState(() {
                          _load = AppServices.of(context).history
                              .load(widget.runId);
                        });
                      }
                    }
                  : null,
              onEventChanged: () {
                // The tap awaited disk work: the runner may have left.
                if (!mounted) return;
                setState(() {
                  _load = AppServices.of(context).history.load(widget.runId);
                });
              },
              onDelete: () => _delete(d),
              onVerdict: d.summary.isFourByFour
                  ? () =>
                        Navigator.of(context)
                            .pushNamed(Routes.verdict, arguments: d.run.id)
                  : null,
            ),
          ),
        );
      },
    );
  }
}

/// The scrolling body, shared with the post-run summary.
class RunDetailBody extends StatelessWidget {
  const RunDetailBody({
    super.key,
    required this.detail,
    this.onFixLaps,
    this.onDelete,
    this.onVerdict,
    this.suggest,
    this.onEventChanged,
  });

  /// Called after the runner tags or untags the run as the event, or edits
  /// its official time; the screen reloads. Null (the post-run summary):
  /// no event rows.
  final VoidCallback? onEventChanged;

  /// A question about this run, shown above its figures.
  final Widget? suggest;
  final RunDetail detail;
  final VoidCallback? onFixLaps;
  final VoidCallback? onDelete;
  final VoidCallback? onVerdict;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final units = services.settings.settings.units;
    final d = detail;
    final a = d.analysis;
    final free = a.freeRun;
    // Rep markers only on a 4x4; a Laps run gets numbered lap chips (A4).
    final route = RouteBuilder.build(
      d.run,
      detection: d.summary.isFourByFour ? a.detection : null,
    );
    final weather = detailWeatherChip(
      weatherChipView(
        analysis: a,
        units: units,
        fetchEnabled: services.settings.settings.weatherPerRun,
      ),
      runEnd: d.run.end,
      now: services.now(),
    );
    final hasRoute = !a.indoor && !route.isEmpty && routeHasShape(route);
    // Null for a run with no elevation (indoor, an import, one recorded
    // before the phone fused its barometer).
    final elev = engine.RunElevation.of(d.run);
    final breakdown = truePaceBreakdownOf(a, units);
    // The heat pace is said once: the weather card carries the breakdown.
    // Only where the card has a pace to stand by: "too hot, raw only" and
    // "fetching" must not sit under a true pace. A test's chip compares
    // distances, so it stays whole.
    final hostsTruePace =
        breakdown != null &&
        d.summary.mode != RecordMode.cooper &&
        (weather?.state == WeatherChipState.adjusted ||
            weather?.state == WeatherChipState.cool);
    // The default max HR is a link to Settings, not a caveat line (#16).
    final defaultMaxHr =
        services.settings.settings.hrZoneMethod ==
            engine.HrZoneMethod.percentMax &&
        services.maxHr.source == MaxHrSource.fallback;
    final clock = engine.RunClock.of(d.run);
    final zoneParts = clock.zoneSeconds(services.hrZones);
    final counted = _revealZones(
      context,
      (fill) => TimeInZone(
        fill: fill,
        clock: clock,
        parts: zoneParts,
        zones: services.hrZones,
        maxHrLine: defaultMaxHr
            ? 'Max HR ${services.maxHr.maxHr} is a default. Set yours'
            : zonesSourceLine(
                services.settings.settings.hrZoneMethod,
                services.maxHr,
              ),
        onMaxHrTap: defaultMaxHr
            ? () => Navigator.of(context).pushNamed(Routes.settings)
            : null,
        onPairStrap: HostCaps.strapPairing
            ? () => Navigator.of(context).pushNamed(Routes.pairing)
            : null,
      ),
    );
    // A run read by the km: what counted leads its splits. A session reads by
    // its reps or laps first and has it further down.
    final byUnit = switch (d.summary.mode) {
      RecordMode.free ||
      RecordMode.treadmill ||
      RecordMode.trail ||
      RecordMode.cooper => true,
      RecordMode.intervals || RecordMode.laps => false,
    };
    final markers =
        d.summary.mode == RecordMode.treadmill &&
        d.run.treadmillMarks.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: Space.screenGutter),
      children: [
        const SizedBox(height: Space.x8),
        _Header(detail: d, units: units, onVerdict: onVerdict),
        const SizedBox(height: Space.x16),
        // A10.6: on run detail the coaching follows the header.
        CoachingSection(runId: d.run.id),
        ?suggest,
        // A6: the weather chip sits under the header, before the map.
        if (weather != null) ...[
          WeatherChip(
            view: weather,
            truePace: hostsTruePace ? breakdown : null,
            trueHeat: truePaceFactorsOf(a)?.heat,
          ),
          const SizedBox(height: Space.x16),
        ],
        // Effort gate: an easy run does not set VO2.
        if (services.live?.gateNoteFor(d.run.id) case final note?) ...[
          Text(
            note,
            key: const ValueKey('easy-effort-vo2'),
            style: RunSoloType.label13.copyWith(
              color: Theme.of(context).extension<RunSoloTokens>()!.inkSecondary,
            ),
          ),
          const SizedBox(height: Space.x16),
        ],
        if (breakdown != null && !hostsTruePace) ...[
          SectionCard(child: TruePaceBreakdown(line: breakdown)),
          const SizedBox(height: Space.x16),
        ],
        // No route (indoor, or no GPS): no empty box, the figures speak.
        if (hasRoute) ...[
          _MapSlot(
            route: route,
            indoor: a.indoor,
            terrain: usesTerrainMap(d.summary.mode),
            plan: d.run.route == null ? null : followedPlanPoints(d.run.route!),
            routeColor: runTypeColor(d.summary, RunSoloTokens.dark),
          ),
          SizedBox(height: d.run.route == null ? Space.x24 : Space.x12),
        ],
        // Follow a route: the route followed and how often the run left it.
        if (d.run.route != null) ...[
          FollowedRouteLine(route: d.run.route!),
          const SizedBox(height: Space.x24),
        ],
        if (byUnit) ...[counted, const SizedBox(height: Space.x16)],
        ..._splitsChart(d, units, elev, services.hrZones, clock),
        if (elev != null) ...[
          SectionCard(
            child: ElevationProfile(
              elevation: elev,
              units: units,
              truePaceSecPerKm: a.truePace?.trueSecPerKm,
            ),
          ),
          const SizedBox(height: Space.x16),
        ],
        if (d.summary.mode == RecordMode.trail)
          TrailRunsSection(runId: d.run.id)
        else if (d.summary.mode == RecordMode.free)
          TrailRunsSection(runId: d.run.id, free: true),
        if (!byUnit || markers) ...[
          SectionCard(
            child: switch (d.summary.mode) {
              RecordMode.intervals => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FourByFourTables(
                    detail: d,
                    units: units,
                    trailing: _DistanceSplits(
                      free: free,
                      splitUnits: splitUnitsOf(d),
                      elevation: elev,
                      units: units,
                    ),
                  ),
                ],
              ),
              RecordMode.laps
                  when d.summary.spec?.templateId ==
                      engine.SessionSpec.fartlekId =>
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FartlekBlock(
                      summary: a.fartlek,
                      timeInBandSeconds: a.laps?.hrPresent == true
                          ? a.laps?.timeInBandSeconds
                          : null,
                      units: units,
                    ),
                    const SizedBox(height: Space.x24),
                    _LapsTable(
                      view: a.laps,
                      units: units,
                      elevation: elev,
                      laps: d.run.laps,
                    ),
                  ],
                ),
              RecordMode.laps => _LapsTable(
                view: a.laps,
                units: units,
                elevation: elev,
                laps: d.run.laps,
              ),
              // Only a belt run with marks gets here: the rest read by the km.
              RecordMode.free ||
              RecordMode.treadmill ||
              RecordMode.trail ||
              RecordMode.cooper => MarkerSplits(
                marks: d.run.treadmillMarks,
                units: units,
              ),
            },
          ),
          const SizedBox(height: Space.x16),
        ],
        // One list child, not two: an extra (empty) child shifts the lazy
        // list's scroll estimate and moves other runs' goldens.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HowHardCard(detail: d),
            EasyDriftCard(detail: d, factors: truePaceFactorsOf(a)),
          ],
        ),
        if (!byUnit) counted,
        const SizedBox(height: Space.x24),
        _SendRow(detail: d),
        _Row(
          label: 'Share card',
          value: '',
          onTap: () => showShareCardSheet(
            context,
            data: runCardData(d.summary, units),
            route: d.analysis.indoor
                ? const []
                : RouteBuilder.build(d.run).points,
          ),
        ),
        if (onEventChanged != null)
          if (fiveKBoardLine(d, units: units) case final line?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.x12),
              child: Text(
                line,
                key: const ValueKey('event-5k-line'),
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
            ),
        if (onEventChanged != null && canTagAsEvent(d))
          _Row(
            key: const ValueKey('event-tag'),
            label: 'Tag as ${kEventNames.parkrun}',
            value: '',
            onTap: () async {
              await services.history.setEventTag(d.run.id, true);
              onEventChanged!();
            },
          ),
        if (onEventChanged != null && (eventTagged(d) || startedAsEvent(d)))
          _Row(
            key: const ValueKey('event-official'),
            label: 'Official time',
            value: d.sidecar.parkrun?.officialTimeSeconds == null
                ? ''
                : Fmt.clock(d.sidecar.parkrun!.officialTimeSeconds! * 1000),
            onTap: () async {
              if (await showOfficialTimeSheet(context, detail: d)) {
                onEventChanged!();
              }
            },
          ),
        if (onEventChanged != null && eventTagged(d))
          _Row(
            key: const ValueKey('event-untag'),
            label: 'Remove ${kEventNames.parkrun} tag',
            value: '',
            onTap: () async {
              await services.history.setEventTag(d.run.id, false);
              onEventChanged!();
            },
          ),
        if (onFixLaps != null)
          _Row(
            label: 'Fix laps',
            value: d.sidecar.lapEdits.isEmpty
                ? ''
                : '${d.sidecar.lapEdits.length} edit${d.sidecar.lapEdits.length == 1 ? '' : 's'}',
            onTap: onFixLaps!,
          ),
        if (onDelete != null) ...[
          const SizedBox(height: Space.x24),
          HoldButton(
            label: 'HOLD TO DELETE',
            icon: LaneIcons.delete,
            color: t.semDanger,
            onHeld: onDelete!,
            haptics: services.settings.settings.haptics,
          ),
        ],
        const SizedBox(height: Space.x24),
      ],
    );
  }
}

/// The zone card; on a just-finished run its bars fill when first seen.
Widget _revealZones(BuildContext context, Widget Function(double fill) zones) {
  final reveal = AfterRunReveal.maybeOf(context);
  if (reveal == null) return SectionCard(child: zones(1));
  return WhenSeen(
    onSeen: reveal.seeZones,
    child: SectionCard(
      child: AnimatedBuilder(
        animation: reveal.zones,
        builder: (context, _) => zones(reveal.zones.value),
      ),
    ),
  );
}

/// "True pace 4:58/km = actual 5:21, hills -0:18, heat -0:05" for a run
/// whose hills or heat moved its pace; null for a flat, cool run (true pace
/// is the actual pace) and for one with nothing to compare. A session reads
/// on its work pace, every other run on its moving pace.
String? truePaceBreakdownOf(engine.RunAnalysis a, Units units) {
  // The same factors as [truePaceFactorsOf].
  final eu = units == Units.mi ? engine.Units.mi : engine.Units.km;
  final work = a.intervals?.avgWorkPaceSecPerKm;
  if (work != null) {
    return engine.TruePaceText.breakdown(
      work,
      a.workFactors,
      eu,
      label: 'True work pace',
    );
  }
  final tp = a.truePace;
  return tp == null
      ? null
      : engine.TruePaceText.breakdown(tp.rawSecPerKm, tp.factors, eu);
}

/// The factors behind [truePaceBreakdownOf]'s line, so a percentage beside
/// it comes from the same numbers as its seconds.
engine.TruePaceFactors? truePaceFactorsOf(engine.RunAnalysis a) =>
    a.intervals?.avgWorkPaceSecPerKm != null
    ? a.workFactors
    : a.truePace?.factors;

/// How long after a run's end "Weather: fetching when online" can still be
/// true: the queue tries on the run finishing and on each app open, and
/// nothing is fetching for a run from last week.
const Duration kWeatherFetchWindow = Duration(hours: 2);

/// The weather chip as run detail shows it: a pending chip only while the
/// fetch can still be in flight, never as a permanent placeholder.
WeatherChipView? detailWeatherChip(
  WeatherChipView? view, {
  required DateTime runEnd,
  required DateTime now,
}) {
  if (view == null) return null;
  if (view.state == WeatherChipState.pending &&
      now.difference(runEnd) > kWeatherFetchWindow) {
    return null;
  }
  return view;
}

class _Header extends StatefulWidget {
  const _Header({required this.detail, required this.units, this.onVerdict});
  final RunDetail detail;
  final Units units;
  final VoidCallback? onVerdict;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  String? _place;
  String? _street;
  String? _custom;
  bool _renamed = false;

  @override
  void initState() {
    super.initState();
    _place = widget.detail.summary.place;
    _street = widget.detail.summary.street;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // An older run, or one the geocoder could not name when it finished:
    // try again now (null when offline or indoors, which stays blank). A run
    // with an area but no street is asked once for the street.
    if ((_place == null || _street == null) &&
        widget.detail.summary.startPoint != null) {
      final id = widget.detail.run.id;
      AppServices.of(context).places.ensure(id).then((p) {
        if (mounted && p != null) {
          setState(() {
            _place = p.area ?? _place;
            _street = p.street ?? _street;
          });
        }
      });
    }
  }

  Future<void> _rename() async {
    final services = AppServices.of(context);
    final current = _renamed ? _custom : widget.detail.summary.customTitle;
    final controller = TextEditingController(
      text: current ?? runIdentityTitle(widget.detail.summary),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        actionsOverflowButtonSpacing: Space.x8,
        title: const Text('Name this run'),
        content: TextField(
          key: const ValueKey('rename-field'),
          controller: controller,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Hill repeats'),
        ),
        actions: [
          TextButton(
            style: dialogButton(),
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          if (current != null)
            TextButton(
              style: dialogButton(),
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Use automatic name'),
            ),
          TextButton(
            style: dialogButton(DialogAction.primary),
            key: const ValueKey('rename-save'),
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    final title = engine.RunIdentity.cleanTitle(result);
    await services.history.setTitle(widget.detail.run.id, title);
    if (mounted) {
      setState(() {
        _custom = title;
        _renamed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final units = widget.units;
    final summary = d.summary;
    final custom = _renamed ? _custom : summary.customTitle;
    final timeWord = engine.RunIdentity.timeOfDay(summary.localStart);
    final free = d.analysis.freeRun;
    final avgHr = free.avgHr;
    final clock = engine.RunClock.of(d.run);
    // A test's own window is its time.
    final moving = d.summary.cooper == null ? movingLine(clock) : null;
    // The test's figures, when this is one (C1 via the index row).
    final cooper = d.summary.cooper;
    // The run banked: a teal field with white type (direction A, 14-Dec-2026),
    // its verdict when a session has one, a lime chip only for a real record.
    const ink = HeroColour.onField;
    final verdict = summary.mode == RecordMode.intervals
        ? summary.verdict
        : null;
    // The time tile's own value (a test's 12:00 window, not the whole run).
    final timeValue = cooper == null
        ? Fmt.clock(d.summary.durationMs)
        : cooper.valid
        ? '12:00'
        : Fmt.clock(
            d.summary.durationMs < engine.CooperProjection.testSeconds * 1000
                ? d.summary.durationMs
                : engine.CooperProjection.testSeconds * 1000,
          );
    // Its minutes, ghosted behind the corner: none for an hour or more.
    final timeParts = timeValue.split(':');
    final minutes = timeParts.length == 2 ? int.parse(timeParts.first) : 0;
    final ghost = minutes > 0 ? '$minutes' : null;
    return Material(
      key: const ValueKey('detail-hero'),
      color: HeroColour.teal,
      clipBehavior: Clip.antiAlias,
      shape: SupremeTheme.heroShape(context, Ledger.radiusHero),
      child: Stack(
        children: [
          if (ghost != null)
            Positioned(
              right: -Space.x16,
              bottom: -Space.x32,
              child: ExcludeSemantics(
                child: Text(
                  ghost,
                  key: const ValueKey('detail-ghost'),
                  softWrap: false,
                  // A decoration: it does not grow with the text size.
                  textScaler: TextScaler.noScaling,
                  style: RunSoloType.display96.copyWith(
                    fontSize: 220,
                    color: HeroColour.ghost,
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(Ledger.cardPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (custom == null) TextSpan(text: '$timeWord '),
                            TextSpan(text: custom ?? runSessionName(summary)),
                          ],
                        ),
                        key: const ValueKey('detail-title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RunSoloType.heading26.copyWith(color: ink),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: IconButton(
                        key: const ValueKey('rename-run'),
                        padding: EdgeInsets.zero,
                        tooltip: 'Rename run',
                        icon: const LaneIcon(
                          LaneIcons.edit,
                          size: 20,
                          color: ink,
                        ),
                        onPressed: _rename,
                      ),
                    ),
                  ],
                ),
                WhereWhenLine(
                  key: const ValueKey('detail-where-when'),
                  place: _place,
                  street: _street,
                  start: summary.start,
                  utcOffsetMin: summary.utcOffsetMin,
                  style: RunSoloType.label13.copyWith(color: ink),
                ),
                if (verdict != null)
                  _RepVerdict(verdict: verdict, onVerdict: widget.onVerdict),
                const SizedBox(height: Space.x12),
                _counting(
                  context,
                  (countUp) => ListenableBuilder(
                    listenable: AppServices.of(context).sessionStrain,
                    builder: (context, _) => _HeroFigures(
                      countUp: countUp,
                      figures: [
                        // A test's own window (27-Sep field test: total time
                        // counted the cool-down).
                        (
                          label: 'time',
                          value: timeValue,
                          spoken: null,
                          wrap: null,
                        ),
                        (
                          label: 'distance',
                          value: Fmt.distance(
                            cooper?.testDistanceM ?? free.distanceM,
                            units,
                          ),
                          spoken: null,
                          wrap: null,
                        ),
                        if (cooper?.primeVo2 case final vo2?)
                          (
                            label: 'VO2 est.',
                            value: '${vo2.round()}',
                            spoken: null,
                            wrap: null,
                          )
                        else if (avgHr == null)
                          (
                            label: 'pace',
                            value: Fmt.pace(movingAverageOf(d, clock), units),
                            spoken: null,
                            wrap: null,
                          )
                        else
                          (
                            label: 'avg hr',
                            value: '${avgHr.round()}',
                            spoken: null,
                            wrap: null,
                          ),
                        // Health Supreme's band-HR strain, only when it has
                        // one.
                        if (AppServices.of(context).sessionStrain.of(d.run.id)
                            case final strain?)
                          (
                            label: 'strain',
                            value: strainText(strain),
                            spoken: null,
                            wrap: (child) => OpenRunInHealth(
                              runId: d.run.id,
                              record: strain,
                              child: child,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // No value yet, run under a day old, Health Supreme installed.
                ListenableBuilder(
                  listenable: AppServices.of(context).sessionStrain,
                  builder: (context, _) =>
                      AppServices.of(context).sessionStrain.of(d.run.id) == null
                      ? StrainWaitingNote(
                          runEnd: d.summary.start.add(
                            Duration(milliseconds: d.summary.durationMs),
                          ),
                          now: AppServices.of(context).now(),
                          ink: ink,
                        )
                      : const SizedBox.shrink(),
                ),
                // Health Supreme's post-run lines (the strain tile above is the strain).
                SynthesisVerdictLines(runId: d.run.id, ink: ink),
                if (d.summary.treadmillTag case final tag?) ...[
                  const SizedBox(height: Space.x8),
                  Text(
                    tag,
                    key: const ValueKey('detail-treadmill-tag'),
                    style: RunSoloType.body15.copyWith(color: ink),
                  ),
                ],
                if (moving != null) ...[
                  const SizedBox(height: Space.x8),
                  Text(
                    moving,
                    key: const ValueKey('detail-moving'),
                    style: RunSoloType.body15.copyWith(color: ink),
                  ),
                ],
                if (verdict != null && verdict.bestIn365Days) ...[
                  const SizedBox(height: Space.x12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: _RecordChip(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef _HeroFigure = ({
  String label,
  String value,
  String? spoken,
  Widget Function(Widget)? wrap,
});

/// The hero's figures, all at one size, in equal columns when they fit and
/// else side by side at their own widths, at the largest size that fits. A
/// unit ("km") is a small suffix, so a distance is as big as the time and the
/// heart rate beside it. When one row would push them under [_floor] (very
/// large text, four figures) they go two to a row.
class _HeroFigures extends StatelessWidget {
  const _HeroFigures({required this.figures, required this.countUp});
  final List<_HeroFigure> figures;
  final bool countUp;

  static const double _size = 36;
  static const double _floor = 22;
  static const double _unitShare = 0.5;
  static const double _gap = Space.x16;

  /// "7.60 km" as "7.60" and " km"; a value with no unit has an empty one.
  static (String, String) _split(String value) {
    final m = RegExp(r'^([\d.,:]+)(\D+)$').firstMatch(value);
    return m == null ? (value, '') : (m[1]!, m[2]!);
  }

  static TextStyle _number(double size) =>
      RunSoloType.display44.copyWith(fontSize: size, color: HeroColour.onField);
  static final TextStyle _label = RunSoloType.micro11.copyWith(
    color: HeroColour.onField,
  );

  static TextSpan _span(String value, double size) {
    final (number, unit) = _split(value);
    return TextSpan(
      text: number,
      style: _number(size),
      children: [TextSpan(text: unit, style: _number(size * _unitShare))],
    );
  }

  static double _width(InlineSpan span, TextScaler scaler) {
    final painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final w = painter.width;
    painter.dispose();
    // Whole pixels up, so rounding never clips the last digit.
    return w.ceilToDouble() + 1;
  }

  /// The figure size, and each column's width (null: equal columns).
  static (double, List<double>?) _fit(
    List<_HeroFigure> figures,
    double width,
    TextScaler scaler,
  ) {
    final n = figures.length;
    final column = (width - _gap * (n - 1)) / n;
    final labels = [
      for (final f in figures)
        _width(TextSpan(text: f.label.toUpperCase(), style: _label), scaler),
    ];
    List<double> at(double size) => [
      for (final f in figures) _width(_span(f.value, size), scaler),
    ];
    if (at(_size).every((w) => w <= column)) return (_size, null);
    for (var size = _size; size >= _floor; size--) {
      final numbers = at(size);
      final widths = [
        for (var i = 0; i < n; i++)
          math.max(
            math.max(numbers[i], labels[i]),
            figures[i].wrap != null ? 48.0 : 0.0,
          ),
      ];
      if (widths.fold(_gap * (n - 1), (a, b) => a + b) <= width) {
        return (size, widths);
      }
    }
    // Equal columns, the size the widest number needs to fit its own.
    var size = _size;
    while (size > 1 && at(size).any((w) => w > column)) {
      size--;
    }
    return (size, null);
  }

  Widget _figure(_HeroFigure f, double size) {
    final (number, unit) = _split(f.value);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (countUp)
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              CountUpText(number, style: _number(size)),
              if (unit.isNotEmpty)
                Text(unit, style: _number(size * _unitShare)),
            ],
          )
        else
          Text.rich(
            _span(f.value, size),
            key: ValueKey('detail-figure-${f.label}'),
            style: _number(size),
            softWrap: false,
          ),
        const SizedBox(height: Space.x4),
        Text(f.label.toUpperCase(), style: _label),
      ],
    );
    if (f.wrap case final wrap?) return wrap(column);
    return f.spoken == null
        ? column
        : Semantics(
            label: f.spoken,
            child: ExcludeSemantics(child: column),
          );
  }

  /// One row; null [widths] is [columns] equal ones.
  Widget _row(
    List<_HeroFigure> row,
    double size,
    List<double>? widths,
    int columns,
  ) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      if (widths == null)
        for (var i = 0; i < columns; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          Expanded(
            child: i < row.length ? _figure(row[i], size) : const SizedBox(),
          ),
        ]
      else
        for (final (i, f) in row.indexed)
          SizedBox(width: widths[i], child: _figure(f, size)),
    ],
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final n = figures.length;
      final (size, widths) = _fit(figures, box.maxWidth, scaler);
      if (n <= 2 || size >= _floor) return _row(figures, size, widths, n);
      final rows = [
        for (var i = 0; i < n; i += 2) figures.sublist(i, math.min(i + 2, n)),
      ];
      // Still one size for all of them: the smallest any number needs.
      final half = (box.maxWidth - _gap) / 2;
      final shared = [
        for (final f in figures) _fit([f], half, scaler).$1,
      ].reduce(math.min);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) const SizedBox(height: Space.x12),
            _row(r, shared, null, 2),
          ],
        ],
      );
    },
  );
}

/// "NEW BEST": lime, ink type, only when the verdict says this run is the
/// best of the year for its session.
class _RecordChip extends StatelessWidget {
  const _RecordChip();

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('detail-record-chip'),
    padding: const EdgeInsets.symmetric(
      horizontal: Space.x12,
      vertical: Space.x8,
    ),
    decoration: BoxDecoration(
      color: HeroColour.lime,
      borderRadius: BorderRadius.circular(Radii.pill),
    ),
    child: Text(
      'NEW BEST',
      style: RunSoloType.label13.copyWith(
        color: HeroColour.onLime,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// [row] with its figures counting up while a just-finished reveal says so.
Widget _counting(BuildContext context, Widget Function(bool) row) {
  final reveal = AfterRunReveal.maybeOf(context);
  if (reveal == null) return row(false);
  return AnimatedBuilder(
    animation: reveal.main,
    builder: (context, _) => row(reveal.counting),
  );
}

/// "Moving 28:15, paused 1:45" when the run has enough time that was not
/// moving to say so; null otherwise. The same figures as "What counted".
String? movingLine(engine.RunClock clock) {
  if (clock.pausedMs + clock.gapMs < 5000) return null;
  final s = clock.seconds;
  return [
    'Moving ${Fmt.clock(s.moving * 1000)}',
    if (s.paused > 0) 'paused ${Fmt.clock(s.paused * 1000)}',
    if (s.gap > 0) 'not recorded ${Fmt.clock(s.gap * 1000)}',
  ].join(', ');
}

/// The run's average moving pace. The app's own figure, except when the
/// recorder stopped for a while: that one counts the gap as moving.
double? movingAverageOf(RunDetail d, engine.RunClock clock) {
  if (clock.gapMs > 0) return clock.avgPaceSecPerKm;
  return d.analysis.freeRun.avgPaceSecPerKm;
}

/// The 4:3 map card, or, when the map has failed to load, one line with
/// Retry (no empty card).
class _MapSlot extends StatefulWidget {
  const _MapSlot({
    required this.route,
    required this.indoor,
    required this.terrain,
    required this.plan,
    required this.routeColor,
  });
  final RouteGeometry route;
  final bool indoor;
  final bool terrain;
  final List<GeoPoint>? plan;
  final Color routeColor;

  @override
  State<_MapSlot> createState() => _MapSlotState();
}

class _MapSlotState extends State<_MapSlot> {
  bool _failed = false;
  int _attempt = 0;
  bool _asked = false;

  /// Play services on this phone; assumed until the check answers, so a
  /// normal phone's map never changes height.
  bool _gms = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    AppServices.of(context).permissions.status().then((p) {
      if (mounted && !p.gmsAvailable) setState(() => _gms = false);
    }, onError: (_) {});
  }

  bool get _realMap => drawsRealMap(
    AppServices.of(context).maps,
    widget.route,
    terrain: widget.terrain,
    gms: _gms,
  );

  /// The map, with the route drawing itself over it on a just-finished run.
  Widget _revealed(Widget map) {
    final reveal = AfterRunReveal.maybeOf(context);
    if (reveal == null) return map;
    return Stack(
      fit: StackFit.expand,
      children: [
        map,
        AfterRunRouteDraw(
          reveal: reveal,
          route: widget.route,
          plan: widget.plan,
          // The line that is underneath: the real map draws it in the run
          // colour, the stand-in shape only does so over a followed route.
          color: _realMap || widget.plan != null ? widget.routeColor : null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    if (_failed) {
      return ConstrainedBox(
        key: const ValueKey('map-failed-line'),
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Map failed to load',
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
            ),
            TextButton(
              key: const ValueKey('map-retry'),
              onPressed: () => setState(() {
                _failed = false;
                _attempt++;
              }),
              child: Text(
                'Retry',
                style: RunSoloType.body15.copyWith(color: t.inkPrimary),
              ),
            ),
          ],
        ),
      );
    }
    return NotificationListener<MapFailedNotification>(
      onNotification: (_) {
        setState(() => _failed = true);
        return true;
      },
      // A real map always gets its 4:3. Only the stand-in drawing of a flat
      // east-west line has nothing to fill it with: a low strip.
      child: _MapFrame(
        key: ValueKey('map-card-$_attempt'),
        strip: !_realMap && widget.plan == null && routeIsFlat(widget.route),
        child: _revealed(
          _MapCard(
            route: widget.route,
            indoor: widget.indoor,
            terrain: widget.terrain,
            plan: widget.plan,
            routeColor: widget.routeColor,
          ),
        ),
      ),
    );
  }
}

class _MapFrame extends StatelessWidget {
  const _MapFrame({super.key, required this.strip, required this.child});
  final bool strip;
  final Widget child;

  static const double stripHeight = 88;

  @override
  Widget build(BuildContext context) => strip
      ? SizedBox(height: stripHeight, child: child)
      : AspectRatio(aspectRatio: 4 / 3, child: child);
}

/// Map card states (A4): route on Google (or the shape fallback), "Indoor
/// run, no route", "Map needs Google Play services".
class _MapCard extends StatefulWidget {
  const _MapCard({
    required this.route,
    required this.indoor,
    this.terrain = false,
    this.plan,
    this.routeColor,
  });
  final RouteGeometry route;
  final bool indoor;

  /// The route the run followed (muted Bone under the run's line).
  final List<GeoPoint>? plan;
  final Color? routeColor;

  /// Free and Trail runs: Google's terrain map.
  final bool terrain;

  @override
  State<_MapCard> createState() => _MapCardState();
}

class _MapCardState extends State<_MapCard> {
  Future<PermissionSnapshot>? _perms;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _perms ??= AppServices.of(context).permissions.status();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final route = widget.route;
    if (widget.indoor || route.isEmpty) {
      return _MapMessage(text: 'Indoor run, no route');
    }
    return FutureBuilder<PermissionSnapshot>(
      future: _perms,
      builder: (context, snap) {
        // Until the GMS check answers, draw our own shape: never a
        // GoogleMap for a frame on a device without Play services.
        if (!snap.hasData) {
          return RouteShape(
            route: route,
            plan: widget.plan,
            color: widget.plan == null ? null : widget.routeColor,
          );
        }
        final gms = snap.data!.gmsAvailable;
        if (!gms &&
            services.maps.available &&
            services.maps.needsGoogle(route, terrain: widget.terrain)) {
          return Stack(
            fit: StackFit.expand,
            children: [
              RouteShape(
                route: route,
                plan: widget.plan,
                color: widget.plan == null ? null : widget.routeColor,
              ),
              Positioned(
                left: Space.x12,
                bottom: Space.x8,
                child: Text(
                  'Map needs Google Play services',
                  style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
                ),
              ),
            ],
          );
        }
        return Semantics(
          button: true,
          label: 'Open full-screen map',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                fullscreenDialog: true,
                builder: (_) => FullScreenMap(
                  route: route,
                  terrain: widget.terrain,
                  plan: widget.plan,
                  routeColor: widget.routeColor,
                ),
              ),
            ),
            child: services.maps.build(
              context,
              route,
              terrain: widget.terrain,
              plan: widget.plan,
              routeColor: widget.routeColor,
            ),
          ),
        );
      },
    );
  }
}

class _MapMessage extends StatelessWidget {
  const _MapMessage({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.bgRaised,
        borderRadius: BorderRadius.circular(Radii.card),
      ),
      child: Text(
        text,
        style: RunSoloType.body15.copyWith(color: t.inkSecondary),
      ),
    );
  }
}

/// Interactive map with a 56 dp close button top left (A4).
class FullScreenMap extends StatefulWidget {
  const FullScreenMap({
    super.key,
    required this.route,
    this.terrain = false,
    this.plan,
    this.routeColor,
  });
  final RouteGeometry route;
  final bool terrain;
  final List<GeoPoint>? plan;
  final Color? routeColor;

  @override
  State<FullScreenMap> createState() => _FullScreenMapState();
}

class _FullScreenMapState extends State<FullScreenMap> {
  int? _highlighted;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          services.maps.build(
            context,
            widget.route,
            interactive: true,
            onLapTap: (i) => setState(() => _highlighted = i),
            terrain: widget.terrain,
            plan: widget.plan,
            routeColor: widget.routeColor,
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(Space.x8),
                child: Material(
                  color: t.bgBase,
                  shape: const CircleBorder(),
                  child: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const LaneIcon(LaneIcons.close),
                    tooltip: 'Close map',
                    constraints: const BoxConstraints(
                      minWidth: 56,
                      minHeight: 56,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_highlighted != null)
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  margin: const EdgeInsets.all(Space.x16),
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.x16,
                    vertical: Space.x8,
                  ),
                  decoration: BoxDecoration(
                    color: t.bgRaised,
                    borderRadius: BorderRadius.circular(Radii.pill),
                  ),
                  child: Text(
                    'Lap ${_highlighted! + 1}',
                    style: RunSoloType.label13.copyWith(color: t.inkPrimary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FourByFourTables extends StatefulWidget {
  const _FourByFourTables({
    required this.detail,
    required this.units,
    this.trailing,
  });
  final RunDetail detail;
  final Units units;

  /// The km splits card, kept with the tables under "All splits".
  final Widget? trailing;

  @override
  State<_FourByFourTables> createState() => _FourByFourTablesState();
}

class _FourByFourTablesState extends State<_FourByFourTables> {
  bool _recoveriesOpen = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final d = widget.detail;
    final a = d.analysis;
    final m = a.intervals;
    final units = widget.units;
    if (m == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            a.detection?.inconsistencyDetail ?? 'No reps found in this run.',
            style: RunSoloType.body17.copyWith(color: t.inkSecondary),
          ),
          if (widget.trailing != null) ...[
            const SizedBox(height: Space.x24),
            widget.trailing!,
          ],
        ],
      );
    }
    final repTime =
        m.kind == engine.IntervalMetricKind.repTime &&
        m.nominalRepMetres != null;
    final short = m.kind == engine.IntervalMetricKind.untrimmedPace;
    // vs last: the verdict's comparison is run-level; per-rep ghosts come
    // from the previous 4x4 when the caller has it (verdict screen). Here we
    // show pace, avg HR and time in zone per rep.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: Space.x24,
          runSpacing: Space.x12,
          children: [
            if (repTime)
              StatTile(
                label: '${m.nominalRepMetres} m average',
                value: m.avgRepSeconds == null
                    ? '--'
                    : Fmt.clock((m.avgRepSeconds! * 1000).round()),
                size: 28,
              )
            else
              StatTile(
                label: 'work pace',
                value: Fmt.pace(m.avgWorkPaceSecPerKm, units),
                size: 28,
              ),
            StatTile(
              label: 'fade',
              value: m.fadeSecPerKm == null
                  ? '--'
                  : '${m.fadeSecPerKm!.round()} s',
              size: 28,
            ),
            StatTile(
              label: 'recovery',
              value: Fmt.pace(m.recoveryPaceSecPerKm, units),
              size: 28,
            ),
            if (m.timeInZoneSeconds != null)
              StatTile(
                label: runHeaderTitle(d.summary) == '4x4'
                    ? 'in 4x4 band'
                    : 'in band',
                value:
                    '${(m.timeInZoneSeconds! / (m.workSeconds == 0 ? 1 : m.workSeconds) * 100).clamp(0, 100).round()}%',
                size: 28,
              ),
          ],
        ),
        const SizedBox(height: Space.x8),
        _AllSplits(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // I3: rep-time sessions list the time for the rep distance; short
              // reps (untrimmed) show peak HR, since HR lags a 30 s effort and
              // there is no time in zone.
              _TableHeader(
                cells: [
                  'Rep',
                  repTime ? 'Time' : 'Pace',
                  short ? 'Peak HR' : 'Avg HR',
                  short ? '' : 'In band',
                ],
              ),
              for (final r in m.reps)
                _TableRow(
                  muted: !r.clean,
                  cells: [
                    'Rep ${r.number}',
                    repTime && r.paceSecPerKm != null
                        ? Fmt.clock(
                            (r.paceSecPerKm! * m.nominalRepMetres!).round(),
                          )
                        : Fmt.pace(r.paceSecPerKm, units),
                    short
                        ? (r.peakHr == null ? '--' : '${r.peakHr}')
                        : (r.meanHr == null ? '--' : '${r.meanHr!.round()}'),
                    short
                        ? ''
                        : r.zoneSeconds == null
                        ? '--'
                        : '${(r.zoneSeconds! / (r.trimmedSeconds == 0 ? 1 : r.trimmedSeconds) * 100).clamp(0, 100).round()}%',
                  ],
                  note: r.clean && a.heat?.adjusts == true
                      ? () {
                          final twin = a.heat!.paceAtDistance(
                            r.paceSecPerKm!,
                            (r.lap.d0M + r.lap.d1M) / 2,
                          );
                          return twin == null
                              ? null
                              : 'Cool-day estimate: '
                                    '${repTime ? Fmt.clock((twin * m.nominalRepMetres!).round()) : Fmt.pace(twin, units)}';
                        }()
                      : !r.clean
                      ? (r.dropped
                            ? 'dropped'
                            : switch (r.interruptReason) {
                                engine.InterruptReason.gpsDropped =>
                                  'GPS dropped',
                                engine.InterruptReason.paused => 'paused',
                                engine.InterruptReason.recordingStopped =>
                                  'recording stopped',
                                null => 'excluded',
                              })
                      : null,
                ),
              const SizedBox(height: Space.x16),
              Semantics(
                button: true,
                label: _recoveriesOpen ? 'Hide recoveries' : 'Show recoveries',
                child: InkWell(
                  onTap: () =>
                      setState(() => _recoveriesOpen = !_recoveriesOpen),
                  child: SizedBox(
                    height: 56,
                    child: Row(
                      children: [
                        Text(
                          'RECOVERIES',
                          style: RunSoloType.micro11.copyWith(
                            color: t.inkSecondary,
                          ),
                        ),
                        const Spacer(),
                        LaneIcon(
                          _recoveriesOpen
                              ? LaneIcons.chevronUp
                              : LaneIcons.chevronDown,
                          color: t.inkSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_recoveriesOpen) ...[
                _TableHeader(cells: const ['Rec', 'Pace', 'Avg HR', '']),
                for (final r in m.recoveries)
                  _TableRow(
                    muted: r.dropped,
                    cells: [
                      'Rec ${r.number}',
                      Fmt.pace(r.paceSecPerKm, units),
                      r.meanHr == null ? '--' : '${r.meanHr!.round()}',
                      '',
                    ],
                  ),
              ],
              if (widget.trailing != null) ...[
                const SizedBox(height: Space.x16),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _LapsTable extends StatelessWidget {
  const _LapsTable({
    required this.view,
    required this.units,
    this.elevation,
    this.laps = const [],
  });
  final engine.LapsSummary? view;
  final Units units;

  /// Adds a Climb column, one entry per recorded lap ([laps]).
  final engine.RunElevation? elevation;
  final List<engine.Lap> laps;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final view = this.view;
    if (view == null) {
      return Text(
        'No laps recorded.',
        style: RunSoloType.body15.copyWith(color: t.inkSecondary),
      );
    }
    final lapClimbs = elevation?.lapClimbs(laps);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: Space.x24,
          runSpacing: Space.x12,
          children: [
            if (view.fastestLapNumber != null)
              StatTile(
                label: 'fastest lap',
                value: 'Lap ${view.fastestLapNumber}',
                size: 28,
              ),
            if (view.spreadSecPerKm != null)
              StatTile(
                label: 'lap spread',
                value: Fmt.paceSpread(view.spreadSecPerKm!, units),
                size: 28,
              ),
            if (view.avgHr != null)
              StatTile(
                label: 'hr avg / max',
                value: '${view.avgHr!.round()} / ${view.maxHr}',
                size: 28,
              ),
            // No band tile: a laps session has no HR band, and the 4x4's
            // 85-95 % band means nothing here (review #15). Fartlek shows
            // its own HR 85-95% line.
          ],
        ),
        const SizedBox(height: Space.x8),
        _AllSplits(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _TableHeader(
                cells: [
                  'Lap',
                  'Time',
                  units == Units.mi ? 'Mi' : 'Km',
                  'Pace',
                  'HR',
                  if (lapClimbs != null) 'Climb',
                ],
              ),
              for (final r in view.laps)
                _TableRow(
                  highlight: r.number == view.fastestLapNumber,
                  muted: !r.scored,
                  cells: [
                    '${r.number}',
                    Fmt.clock((r.movingSeconds * 1000).round()),
                    Fmt.distanceBare(r.distanceM, units),
                    Fmt.pace(r.paceSecPerKm, units),
                    r.meanHr == null ? '--' : '${r.meanHr!.round()}',
                    if (lapClimbs != null)
                      r.number - 1 < lapClimbs.length
                          ? _climbCell(lapClimbs[r.number - 1], units)
                          : '--',
                  ],
                ),
            ],
          ),
        ),
        if (view.laps.isEmpty)
          Text(
            'No laps recorded.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
      ],
    );
  }
}

/// "+12 m" for a stretch's climb; "0 m" on the flat. The descent is in the
/// elevation card, a table cell has room for one figure.
String _climbCell(engine.Climb c, Units units) {
  final v = Fmt.elevation(c.ascentM, units);
  return c.ascentM >= 0.5 ? '+$v' : v;
}

/// Distance splits describe the recorded run even when INT finds no reps.
/// The engine's FreeRunSummary uses sample-crossing times, not inferred reps;
/// this card does not claim a clean 5K for a broken GPS stretch. A table, not
/// a second bar chart: the zone-coloured chart above is the one km chart
/// (review #16), so this sits with the other tables under "All splits".
class _DistanceSplits extends StatelessWidget {
  const _DistanceSplits({
    required this.free,
    required this.splitUnits,
    required this.units,
    this.elevation,
  });
  final engine.FreeRunSummary free;
  final Units splitUnits;
  final engine.RunElevation? elevation;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final unit = splitUnits == Units.mi ? 'MI' : 'KM';
    final splits = free.splitsSecPerUnit;
    final climbs = elevation?.unitClimbs(
      splitUnits == Units.mi ? 1609.344 : 1000,
    );
    final quickest = splits.isEmpty
        ? -1
        : splits.indexOf(splits.reduce((a, b) => a < b ? a : b));
    return Column(
      key: const ValueKey('run-distance-splits'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$unit SPLITS',
          style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x4),
        Text(
          'Recorded time for each full $unit, including any pauses.',
          style: RunSoloType.label13.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x8),
        if (splits.isEmpty)
          Text(
            'No full $unit recorded.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          )
        else ...[
          _TableHeader(cells: [unit, 'Time', if (climbs != null) 'Climb']),
          for (var i = 0; i < splits.length; i++)
            _TableRow(
              highlight: i == quickest,
              cells: [
                '${i + 1}',
                Fmt.clock((splits[i] * 1000).round()),
                if (climbs != null)
                  i < climbs.length ? _climbCell(climbs[i], units) : '--',
              ],
            ),
        ],
      ],
    );
  }
}

/// Treadmill: one row per marker the runner tapped, with the stretch since
/// the last one (the first starts at 0). Speed is the belt speed over that
/// stretch, from the marks alone.
/// Public for its widget test.
class MarkerSplits extends StatelessWidget {
  const MarkerSplits({super.key, required this.marks, required this.units});
  final List<engine.TreadmillMark> marks;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final mi = units == Units.mi;
    final splits = engine.TreadmillSplits.of(marks);
    final speedUnit = mi ? 'mph' : 'km/h';
    String speed(engine.TreadmillSplit sp) {
      final mps = sp.mps;
      if (mps == null) return '--';
      final v = mi
          ? engine.TreadmillSplits.mpsToMph(mps)
          : engine.TreadmillSplits.mpsToKmh(mps);
      return v.toStringAsFixed(1);
    }

    return Column(
      key: const ValueKey('run-marker-splits'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'MARKER SPLITS',
          style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x4),
        Text(
          'Moving time between the markers you tapped.',
          style: RunSoloType.label13.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x8),
        _TableHeader(cells: [mi ? 'MI' : 'KM', 'Time', speedUnit]),
        for (var i = 0; i < splits.length; i++)
          _TableRow(
            highlight: false,
            cells: [
              Fmt.distanceBare(splits[i].toM, units),
              Fmt.clock(splits[i].ms),
              speed(splits[i]),
            ],
          ),
      ],
    );
  }
}

/// The unit a run's splits are per: the file's own unit, chosen at Start.
/// The display unit can differ if the setting changed since.
Units splitUnitsOf(RunDetail d) =>
    d.run.units == engine.Units.mi ? Units.mi : Units.km;

/// The tables stay on run detail, but behind this closed-by-default row so
/// the chart above leads.
class _AllSplits extends StatefulWidget {
  const _AllSplits({required this.child});
  final Widget child;

  @override
  State<_AllSplits> createState() => _AllSplitsState();
}

class _AllSplitsState extends State<_AllSplits> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: _open ? 'Hide all splits' : 'Show all splits',
          child: InkWell(
            key: const ValueKey('all-splits-toggle'),
            onTap: () => setState(() => _open = !_open),
            child: SizedBox(
              height: 56,
              child: Row(
                children: [
                  Text(
                    'ALL SPLITS',
                    style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
                  ),
                  const Spacer(),
                  LaneIcon(
                    _open ? LaneIcons.chevronUp : LaneIcons.chevronDown,
                    color: t.inkSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open) widget.child,
      ],
    );
  }
}

/// The verdict headline of a session, in the hero. Taps through to the
/// verdict screen when the caller has one.
class _RepVerdict extends StatelessWidget {
  const _RepVerdict({required this.verdict, this.onVerdict});
  final engine.Verdict verdict;
  final VoidCallback? onVerdict;

  @override
  Widget build(BuildContext context) {
    final v = verdict;
    return Semantics(
      button: onVerdict != null,
      child: InkWell(
        key: const ValueKey('detail-verdict'),
        onTap: onVerdict,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  v.headline.text,
                  // BASELINE SET is not a result: section-title size, so it
                  // does not out-shout the page.
                  style:
                      (v.headline == engine.VerdictHeadline.baselineSet
                              ? RunSoloType.heading19
                              : RunSoloType.display44)
                          // White on teal (4.77:1) for every headline, the quiet
                          // ones included: no 70% white on text.
                          .copyWith(color: HeroColour.onField),
                ),
              ),
              if (onVerdict != null)
                const LaneIcon(
                  LaneIcons.chevronRight,
                  color: HeroColour.onField,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// True Pace for the chart when the run has a hills or heat effect to take
/// out; the plain pace otherwise (so a flat, cool run says "pace").
bool _chartUsesTruePace(RecordMode mode, engine.RunAnalysis a) {
  if (mode == RecordMode.intervals) {
    return a.intervals != null && !a.workFactors.neutral;
  }
  final tp = a.truePace;
  return tp != null && !tp.factors.neutral;
}

/// Home's per-unit bars: moving pace when the [run] is given, as run detail
/// opens on, else the clock pace.
List<SplitBar> splitBarsOf(
  engine.FreeRunSummary free,
  Units splitUnits,
  Units displayUnits, {
  engine.RunFile? run,
  engine.HrZones? zones,
}) {
  final unitM = splitUnits == Units.mi ? 1609.344 : 1000.0;
  final name = splitUnits == Units.mi ? 'mi' : 'km';
  final moving = run == null
      ? const <engine.UnitSplit>[]
      : engine.RunClock.of(run).splits(unitM, null);
  return [
    for (var i = 0; i < free.splitsSecPerUnit.length; i++)
      () {
        final pace = free.splitsSecPerUnit[i] <= 0
            ? null
            : i < moving.length && moving[i].full
            ? moving[i].movingPaceSecPerKm
            : free.splitsSecPerUnit[i] * 1000 / unitM;
        final zone = pace == null || run == null || zones == null
            ? null
            : dominantZoneOf(
                run,
                zones,
                (s) => s.distM >= i * unitM && s.distM < (i + 1) * unitM,
              );
        return SplitBar(
          label: '${i + 1}',
          paceSecPerKm: pace,
          zone: zone,
          readout: pace == null
              ? null
              : [
                  '$name ${i + 1}',
                  Fmt.paceUnit(pace, displayUnits),
                  if (zone != null) 'Z$zone',
                ].join(' · '),
          semantics: pace == null
              ? null
              : '${splitUnits == Units.mi ? 'Mile' : 'Kilometre'} ${i + 1}, '
                    '${paceWords(pace, displayUnits)}'
                    '${zone == null ? '' : ', zone $zone'}',
        );
      }(),
  ];
}

double _trueOr(
  double raw,
  bool truePace,
  double? grade,
  engine.HeatAdjustment? heat,
  double midpointM,
) => truePace
    ? engine.TruePace.factors(
        gradeFactor: grade,
        slowdown: heat?.fraction,
        midpointM: midpointM,
        ramp: engine.HeatModel.distanceRamp,
      ).apply(raw)
    : raw;

/// One bar per lap, same rules.
List<SplitBar> lapBarsOf(
  engine.LapsSummary view,
  Units displayUnits, {
  engine.RunFile? run,
  engine.HrZones? zones,
  List<engine.Lap> laps = const [],
  engine.RunElevation? elevation,
  engine.HeatAdjustment? heat,
  bool truePace = false,
}) {
  final climbs = elevation?.lapClimbs(laps);
  return [
    for (final r in view.laps)
      () {
        final pace = !r.scored || r.paceSecPerKm == null
            ? null
            : _trueOr(
                r.paceSecPerKm!,
                truePace,
                elevation?.gradeFactorBetweenM(r.lap.d0M, r.lap.d1M),
                heat,
                (r.lap.d0M + r.lap.d1M) / 2,
              );
        final climb = climbs != null && r.number - 1 < climbs.length
            ? _climbCell(climbs[r.number - 1], displayUnits)
            : null;
        final hr = r.meanHr == null ? null : '${r.meanHr!.round()} bpm';
        final zone = pace == null || run == null || zones == null
            ? null
            : dominantZoneOf(
                run,
                zones,
                (s) => s.tMs >= r.lap.t0Ms && s.tMs < r.lap.t1Ms,
              );
        return SplitBar(
          label: '${r.number}',
          paceSecPerKm: pace,
          zone: zone,
          readout: pace == null
              ? null
              : [
                  'Lap ${r.number}',
                  Fmt.paceUnit(pace, displayUnits),
                  if (zone != null) 'Z$zone',
                  ?hr,
                  ?climb,
                ].join(' · '),
          semantics: pace == null
              ? null
              : 'Lap ${r.number}, ${paceWords(pace, displayUnits)}'
                    '${hr == null ? '' : ', $hr'}',
        );
      }(),
  ];
}

/// The pace chart for the run's mode. Empty when there is nothing to chart.
List<Widget> _splitsChart(
  RunDetail d,
  Units units,
  engine.RunElevation? elev,
  engine.HrZones zones,
  engine.RunClock clock,
) {
  final a = d.analysis;
  final mode = d.summary.mode;
  final truePace = _chartUsesTruePace(mode, a);
  final Widget? chart;
  if (mode == RecordMode.intervals) {
    final m = a.intervals;
    final reps = m == null
        ? const <RepBarDatum>[]
        : repBarData(d, null, zones: zones);
    chart = reps.length >= 2
        ? _RepsChart(reps: reps, units: units, truePace: truePace, a: a)
        : _unitSplits(d, units, elev, zones, clock);
  } else if (mode == RecordMode.laps) {
    final view = a.laps;
    chart = view == null
        ? null
        : SplitsBars(
            title: 'PACE PER LAP',
            units: units,
            truePace: truePace,
            noHrColor: (t) => runTypeColor(d.summary, t),
            bars: lapBarsOf(
              view,
              units,
              run: d.run,
              zones: zones,
              laps: d.run.laps,
              elevation: elev,
              heat: a.heat,
              truePace: truePace,
            ),
          );
  } else {
    chart = _unitSplits(d, units, elev, zones, clock);
  }
  return [
    if (chart != null) ...[
      SectionCard(child: chart),
      const SizedBox(height: Space.x16),
    ],
  ];
}

Widget _unitSplits(
  RunDetail d,
  Units units,
  engine.RunElevation? elev,
  engine.HrZones zones,
  engine.RunClock clock,
) {
  final splitUnits = splitUnitsOf(d);
  final unitM = splitUnits == Units.mi ? 1609.344 : 1000.0;
  final climbs = elev?.unitClimbs(unitM);
  // A test's own result has its own heat rule.
  final heat = d.summary.mode == RecordMode.cooper ? null : d.analysis.heat;
  final truePace = _chartUsesTruePace(d.summary.mode, d.analysis);
  return UnitSplits(
    clock: clock,
    splitUnits: splitUnits,
    units: units,
    movingAvg: movingAverageOf(d, clock),
    elapsedAvg: clock.elapsedPaceSecPerKm,
    noHrColor: (t) => runTypeColor(d.summary, t),
    lines: [
      for (final s in clock.splits(unitM, zones))
        () {
          final pace = s.movingPaceSecPerKm;
          final from = s.index * unitM, middle = from + s.distanceM / 2;
          return SplitLine(
            s,
            climb: climbs != null && s.index < climbs.length
                ? _climbCell(climbs[s.index], units)
                : null,
            truePace: pace == null || !truePace
                ? null
                : _trueOr(
                    pace,
                    true,
                    elev?.gradeFactorBetweenM(from, from + s.distanceM),
                    heat,
                    middle,
                  ),
            coolDay: pace == null || heat?.adjusts != true
                ? null
                : heat!.paceAtDistance(pace, middle),
          );
        }(),
    ],
  );
}

/// The session's reps as bars, the style the verdict already uses; True Pace
/// when the work has a hills or heat effect to take out. Tap a row to read
/// its pace, heart rate and time in band above the bars.
class _RepsChart extends StatefulWidget {
  const _RepsChart({
    required this.reps,
    required this.units,
    required this.truePace,
    required this.a,
  });
  final List<RepBarDatum> reps;
  final Units units;
  final bool truePace;
  final engine.RunAnalysis a;

  @override
  State<_RepsChart> createState() => _RepsChartState();
}

class _RepsChartState extends State<_RepsChart> {
  int? _selected;

  String? _readout(List<RepBarDatum> data, int i) {
    final m = widget.a.intervals;
    if (m == null || i >= m.reps.length) return null;
    final r = m.reps[i];
    final d = data[i];
    final pace = d.paceSecPerKm;
    final String? shown = pace == null
        ? null
        : d.repMetres != null
        ? Fmt.clock((pace * d.repMetres!).round())
        : Fmt.paceUnit(pace, widget.units);
    final inBand = r.zoneSeconds == null || r.trimmedSeconds == 0
        ? null
        : '${(r.zoneSeconds! / r.trimmedSeconds * 100).clamp(0, 100).round()}% in band';
    return [
      d.label,
      shown ?? (d.reason ?? 'no pace'),
      if (d.zone != null) 'Z${d.zone}',
      if (r.meanHr != null) '${r.meanHr!.round()} bpm',
      ?inBand,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final truePace = widget.truePace;
    final data = truePace
        ? [
            for (final r in widget.reps)
              RepBarDatum(
                label: r.label,
                paceSecPerKm: r.paceSecPerKm == null
                    ? null
                    : widget.a.workFactors.apply(r.paceSecPerKm!),
                repMetres: r.repMetres,
                zone: r.zone,
                excluded: r.excluded,
                reason: r.reason,
              ),
          ]
        : widget.reps;
    const rowH = RepBars.barHeight + RepBars.rowGap;
    final sel = _selected != null && _selected! < data.length
        ? _selected
        : null;
    final readout = sel == null ? null : _readout(data, sel);
    return Column(
      key: const ValueKey('rep-bars-chart'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          truePace ? 'WORK PACE PER REP · TRUE PACE' : 'WORK PACE PER REP',
          style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x8),
        // One line whatever the text size (a long readout shrinks to fit), so
        // picking a rep never moves the bars.
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(20),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              readout ?? 'Tap a rep to see its detail',
              key: const ValueKey('rep-readout'),
              softWrap: false,
              style: RunSoloType.label13.copyWith(
                color: readout == null ? t.inkMuted : t.inkPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: Space.x8),
        GestureDetector(
          key: const ValueKey('rep-chart-area'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            final i = (d.localPosition.dy / rowH).floor().clamp(
              0,
              data.length - 1,
            );
            setState(() => _selected = _selected == i ? null : i);
          },
          child: Stack(
            children: [
              if (sel != null)
                Positioned(
                  left: -4,
                  right: -4,
                  top: sel * rowH - 4,
                  height: RepBars.barHeight + 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.inkPrimary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              RepBars(
                reps: data,
                units: widget.units,
                showDelta: false,
                fadeProgress: 0,
                minSpanSec: SplitsBars.minSpanSec,
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.x8),
        Text(
          truePace
              ? 'Longer is faster. True pace takes hills and heat out. '
                    'It is an estimate.'
              : 'Longer is faster.',
          style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
        ),
      ],
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.cells});
  final List<String> cells;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.x8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.lineHair)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < cells.length; i++)
            Expanded(
              flex: i == 0 ? 3 : 2,
              child: Text(
                cells[i].toUpperCase(),
                textAlign: i == 0 ? TextAlign.left : TextAlign.right,
                style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
              ),
            ),
        ],
      ),
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow({
    required this.cells,
    this.muted = false,
    this.highlight = false,
    this.note,
  });
  final List<String> cells;
  final bool muted;
  final bool highlight;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final color = muted ? t.semNoise : t.inkPrimary;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(vertical: Space.x8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.lineHair)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < cells.length; i++)
                Expanded(
                  flex: i == 0 ? 3 : 2,
                  child: Padding(
                    padding: EdgeInsets.only(left: i == 0 ? 0 : Space.x8),
                    child: Text(
                      cells[i],
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      textAlign: i == 0 ? TextAlign.left : TextAlign.right,
                      style: RunSoloType.label13.copyWith(
                        fontSize: 15,
                        color: color,
                        fontWeight: highlight
                            ? FontWeight.w700
                            : FontWeight.w500,
                        decoration: muted ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (note != null)
            Text(note!, style: RunSoloType.micro11.copyWith(color: t.semNoise)),
        ],
      ),
    );
  }
}

/// "Send": opens the Send sheet; the value says where the run already went
/// (and, for an automatic target, whether a retry is waiting).
class _SendRow extends StatefulWidget {
  const _SendRow({required this.detail});
  final RunDetail detail;

  @override
  State<_SendRow> createState() => _SendRowState();
}

class _SendRowState extends State<_SendRow> {
  late engine.RunSidecar _sidecar = widget.detail.sidecar;

  Future<void> _open() async {
    final services = AppServices.of(context);
    final sent = await showSendSheet(
      context,
      runId: widget.detail.run.id,
      sidecar: _sidecar,
    );
    if (sent != true || !mounted) return;
    final fresh = await services.history.load(widget.detail.run.id);
    if (fresh != null && mounted) setState(() => _sidecar = fresh.sidecar);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final s = services.settings.settings;
    String value = '';
    for (final t in services.sender.targets.where((t) => t.listed)) {
      final line = sendStateLine(
        t,
        _sidecar.sends[t.id],
        autoOn: t.isEnabled(s),
      );
      if (line != null) {
        value = line;
        break;
      }
    }
    return _Row(label: 'Send', value: value, onTap: _open);
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: t.lineHair),
              bottom: BorderSide(color: t.lineHair),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                ),
              ),
              Text(
                value,
                style: RunSoloType.label13.copyWith(color: t.inkSecondary),
              ),
              const SizedBox(width: Space.x8),
              LaneIcon(LaneIcons.chevronRight, size: 20, color: t.inkSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fartlek summary (plan §3.5): surge count, surge time, surge pace against
/// easy pace, HR time in band. Informational only; no verdict word.
class FartlekBlock extends StatelessWidget {
  const FartlekBlock({
    super.key,
    required this.summary,
    required this.units,
    this.timeInBandSeconds,
  });

  /// The engine's summary (I3 `RunAnalysis.fartlek`); null = no surges.
  final engine.FartlekSummary? summary;
  final Units units;

  /// HR time in the Laps band (85–95 % of max), when a strap was on.
  final double? timeInBandSeconds;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final s = summary;
    if (s == null || s.surgeCount == 0) {
      return Text(
        'No surges marked. Press LAP at the start and end of each surge.',
        key: const ValueKey('fartlek-empty'),
        style: RunSoloType.body15.copyWith(color: t.inkSecondary),
      );
    }
    final unit = units == Units.mi ? '/mi' : '/km';
    return Column(
      key: const ValueKey('fartlek-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'FARTLEK',
          style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x8),
        Row(
          children: [
            Expanded(
              child: StatTile(label: 'SURGES', value: '${s.surgeCount}'),
            ),
            Expanded(
              child: StatTile(
                label: 'SURGE TIME',
                value: Fmt.clock((s.surgeSeconds * 1000).round()),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.x16),
        Row(
          children: [
            Expanded(
              child: StatTile(
                label: 'SURGE PACE $unit',
                value: Fmt.pace(s.avgSurgePaceSecPerKm, units),
              ),
            ),
            Expanded(
              child: StatTile(
                label: 'EASY PACE $unit',
                value: Fmt.pace(s.avgEasyPaceSecPerKm, units),
              ),
            ),
          ],
        ),
        if (timeInBandSeconds != null) ...[
          const SizedBox(height: Space.x16),
          StatTile(
            label: 'HR 85-95%',
            value: Fmt.clock((timeInBandSeconds! * 1000).round()),
          ),
        ],
      ],
    );
  }
}
