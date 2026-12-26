import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../share/share_card.dart';
import '../share/share_card_sheet.dart';
import '../state/block_plan.dart';
import '../state/history_store.dart';
import '../state/load_guard.dart';
import '../state/load_history.dart';
import '../state/max_hr.dart';
import '../state/zone_histogram.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../theme/zones.dart';
import '../widgets/chrome.dart';
import '../widgets/easy_drift_card.dart';
import '../widgets/run_type_color.dart';
import '../widgets/section_card.dart';
import '../widgets/unit_splits.dart';
import 'moment_screen.dart' show MomentButtons;
import 'run_detail_screen.dart';

/// Everything [RunMomentScreen] shows, from the run and the app's own rules.
@immutable
class RunMomentFacts {
  const RunMomentFacts({
    required this.moment,
    required this.clock,
    required this.splits,
    required this.splitUnits,
    required this.zoneSeconds,
    this.zones,
    this.load,
    this.plan,
    this.weekLoad,
  });

  final engine.RunMoment moment;
  final engine.RunClock clock;

  /// The full splits only.
  final List<engine.UnitSplit> splits;
  final Units splitUnits;
  final List<int> zoneSeconds;

  /// Null while the max heart rate is only a default.
  final engine.HrZones? zones;

  /// This run's load; null when its weight is a guess.
  final int? load;

  /// The session it counts for, and the block's count.
  final ({engine.BlockSession session, bool eased, int counted, int total})?
  plan;

  /// This week's load so far, this run in it; null when most of it is a
  /// guess, and when this is the week's only run.
  final int? weekLoad;

  /// Null when the run has no moment: it is not a plain run on the road, or
  /// its own numbers do not prove one.
  static RunMomentFacts? of(
    AppServices services,
    RunDetail d,
    List<RunSummary> all, {
    double? halfFade,
  }) {
    if (d.summary.mode != RecordMode.free ||
        d.summary.isParkrun ||
        d.run.onTreadmill) {
      return null;
    }
    final max = services.maxHr;
    final known = max.source != MaxHrSource.fallback;
    final zones = services.hrZones;
    final clock = engine.RunClock.of(d.run);
    final splitUnits = splitUnitsOf(d);
    final unitM = splitUnits == Units.mi ? 1609.344 : 1000.0;
    final splits = clock.splits(unitM, zones);
    final zoneSeconds = clock.zoneSeconds(zones);
    final moment = engine.RunMoment.of(
      clock: clock,
      splits: splits,
      gpsQuality: d.analysis.gpsQuality,
      maxKnown: known,
      zoneSeconds: zoneSeconds,
      climbs: engine.RunElevation.of(d.run)?.unitClimbs(unitM),
      drift: easyDriftOf(d, services),
      halfFade: halfFade,
    );
    if (moment == null) return null;

    var scores = const <engine.IdentityLane, engine.IdentityScore>{};
    try {
      scores = services.live?.identityScores() ?? scores;
    } catch (_) {
      // No estimate: pace weights and the plan's load check go without it.
    }
    final now = services.now();
    final ctx = PlanContext(
      runs: all,
      scores: scores,
      now: now,
      maxHr: max.maxHr,
    );
    final view = ctx.view(
      services.plans.plan,
      loadDismissed: LoadDismissal.dismissed(services.settings.settings, now),
    );
    final slot = view?.all
        .where(
          (s) => s.status == engine.BlockStatus.done && s.runId == d.run.id,
        )
        .firstOrNull;
    final load = LoadWire.of(d.summary, maxHr: max.maxHr, vdot: ctx.vdot);
    final week = LoadHistoryInputs.weeks(
      all,
      now: now,
      zones: zones,
      maxHr: max.maxHr,
      vdot: ctx.vdot,
    ).lastOrNull;
    return RunMomentFacts(
      moment: moment,
      clock: clock,
      splits: [
        for (final s in splits)
          if (s.full) s,
      ],
      splitUnits: splitUnits,
      zoneSeconds: zoneSeconds,
      zones: known ? zones : null,
      load: load == null || load.basis == 'assumed' ? null : load.load.round(),
      plan: slot == null
          ? null
          : (
              session: slot.session,
              eased: slot.eased,
              counted: view!.doneCount,
              total: view.totalCount,
            ),
      weekLoad: week == null || week.mostlyAssumed || week.runs < 2
          ? null
          : week.load.round(),
    );
  }
}

/// The words for a [engine.RunMoment], from the figures the splits show.
abstract final class RunMomentText {
  static String title(engine.RunMoment m) => switch (m.kind) {
    engine.RunMomentKind.held => 'Second half held',
    engine.RunMomentKind.faster => 'Faster second half',
    engine.RunMomentKind.easy => 'Kept it easy',
  };

  static String figure(engine.RunMoment m, Units units) => switch (m.kind) {
    engine.RunMomentKind.easy =>
      '${Fmt.clock(m.easySeconds! * 1000)} in Z1 and Z2',
    _ => [
      Fmt.paceUnit(m.paceSecPerKm, units),
      if (m.avgHr != null) '${m.avgHr} bpm',
    ].join(' · '),
  };

  static String proof(RunMomentFacts f, Units units) {
    final m = f.moment;
    final unit = f.splitUnits == Units.mi ? 'Mile' : 'Km';
    final span = '$unit ${m.from + 1} to ${m.to + 1}';
    switch (m.kind) {
      case engine.RunMomentKind.held:
        final part = f.splits.sublist(m.from, m.to + 1);
        final paces = [for (final s in part) s.movingPaceSecPerKm!];
        final spread = paces.reduce(math.max) - paces.reduce(math.min);
        final beats = part.last.avgHr != null && part.first.avgHr != null
            ? part.last.avgHr!.round() - part.first.avgHr!.round()
            : null;
        final same = Fmt.paceSpread(spread, units);
        return [
          same.startsWith('0 ')
              ? '$span at the same pace'
              : '$span within $same',
          if (m.avgHr != null && beats != null)
            beats == 0
                ? 'heart rate level${m.zone == null ? '' : ' in Z${m.zone}'}'
                : 'heart rate ${beats > 0 ? 'up' : 'down'} ${beats.abs()} bpm',
        ].join(' · ');
      case engine.RunMomentKind.faster:
        return '$span, from ${Fmt.paceUnit(m.beforeSecPerKm, units)} in the '
            'first half';
      case engine.RunMomentKind.easy:
        final share = (m.easySeconds! * 100 / f.clock.seconds.moving).round();
        return '$share% of moving time · drift ${m.driftPct}%';
    }
  }
}

/// After a run that broke no best: the one good thing its own numbers prove,
/// over the chart that proves it, then what the run was and what it counts
/// for. A run that proves nothing has no such screen.
class RunMomentScreen extends StatelessWidget {
  const RunMomentScreen({
    super.key,
    required this.detail,
    required this.facts,
    this.onShare,
  });
  final RunDetail detail;
  final RunMomentFacts facts;

  /// Overrides the share flow (tests).
  final VoidCallback? onShare;

  void _share(BuildContext context, RunSoloTokens t, Units units) {
    if (onShare != null) return onShare!();
    final m = facts.moment;
    showShareCardSheet(
      context,
      data: MomentCardData(
        eyebrow: RunMomentText.title(m),
        // Heart rate stays off a shared card.
        big: m.kind == engine.RunMomentKind.easy
            ? RunMomentText.figure(m, units)
            : Fmt.paceUnit(m.paceSecPerKm, units),
        detail: Fmt.distance(detail.run.distanceM, units),
        colour: runTypeColor(detail.summary, t),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final units = AppServices.of(context).settings.settings.units;
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    return Scaffold(
      key: const ValueKey('run-moment'),
      backgroundColor: t.bgBase,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(Space.screenGutter),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          runIdentityTitle(detail.summary),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: RunSoloType.heading19.copyWith(
                            color: t.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.x12),
                      LaneIcon(
                        LaneIcons.checkCircle,
                        size: 20,
                        color: t.semImproving,
                      ),
                      const SizedBox(width: Space.x4),
                      Text(
                        'Finished',
                        style: RunSoloType.label13.copyWith(
                          color: t.semImproving,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.x12),
                  _Hero(facts: facts, units: units),
                  const SizedBox(height: Space.x12),
                  SectionCard(
                    child: _Numbers(detail: detail, facts: facts, units: units),
                  ),
                  const SizedBox(height: Space.x12),
                  SectionCard(
                    padding: EdgeInsets.zero,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: const ValueKey('run-moment-splits'),
                        borderRadius: BorderRadius.circular(Ledger.radiusCard),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                RunDetailScreen(runId: detail.run.id),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(Space.x16),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'View splits and pauses',
                                  style: RunSoloType.body15.copyWith(
                                    color: t.inkPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (facts.clock.stops.length case final n
                                  when n > 0)
                                Text(
                                  '$n stop${n == 1 ? '' : 's'}',
                                  style: small,
                                ),
                              const SizedBox(width: Space.x4),
                              LaneIcon(
                                LaneIcons.chevronRight,
                                size: 20,
                                color: t.inkSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.screenGutter,
                Space.x8,
                Space.screenGutter,
                Space.x24,
              ),
              child: MomentButtons(
                ink: Ledger.text,
                onInk: Ledger.card,
                onShare: () => _share(context, t, units),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.facts, required this.units});
  final RunMomentFacts facts;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final m = facts.moment;
    final muted = RunSoloType.body15.copyWith(color: Ledger.heroInkMuted);
    Widget big(String text, Key key) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        key: key,
        style: RunSoloType.display44.copyWith(color: Ledger.heroInk),
      ),
    );
    // Shares as What counted rounds them.
    final shares = ZoneShares.largestRemainder([
      for (final s in facts.zoneSeconds) s.toDouble(),
    ], facts.clock.seconds.moving.toDouble());
    var most = 1;
    for (var z = 2; z <= 5; z++) {
      if (facts.zoneSeconds[z] > facts.zoneSeconds[most]) most = z;
    }
    final paused = facts.clock.seconds.paused;
    return Container(
      padding: const EdgeInsets.all(Ledger.cardPad),
      decoration: BoxDecoration(
        color: Ledger.hero,
        borderRadius: BorderRadius.circular(Ledger.radiusHero),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          big(RunMomentText.title(m), const ValueKey('run-moment-title')),
          big(
            RunMomentText.figure(m, units),
            const ValueKey('run-moment-figure'),
          ),
          const SizedBox(height: Space.x4),
          Text(
            RunMomentText.proof(facts, units),
            key: const ValueKey('run-moment-proof'),
            style: muted,
          ),
          const SizedBox(height: Space.x12),
          Container(
            padding: const EdgeInsets.all(Space.x12),
            decoration: BoxDecoration(
              color: Ledger.card,
              borderRadius: BorderRadius.circular(Ledger.radiusCard),
            ),
            child: RunMomentChart(facts: facts, units: units),
          ),
          if (paused > 0 ||
              (facts.zones != null && facts.zoneSeconds[most] > 0)) ...[
            const SizedBox(height: Space.x12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: Space.x12,
              children: [
                if (facts.zones != null && facts.zoneSeconds[most] > 0)
                  Text(
                    '${Fmt.clock(facts.zoneSeconds[most] * 1000)} in Z$most '
                    '(${shares[most]}%)',
                    style: muted.copyWith(fontWeight: FontWeight.w700),
                  ),
                if (paused > 0)
                  Text(
                    '${Fmt.clock(paused * 1000)} paused, left out',
                    style: muted,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The run's own splits: pace over each, the heart rate as a line (the pace
/// when the proof has none), and each stop under its split. The splits that
/// prove the moment are lit.
class RunMomentChart extends StatelessWidget {
  const RunMomentChart({super.key, required this.facts, required this.units});
  final RunMomentFacts facts;
  final Units units;

  static const double _height = 104;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final brightness = Theme.of(context).brightness;
    final scaler = MediaQuery.textScalerOf(context);
    final m = facts.moment;
    final splits = facts.splits;
    final hr = m.avgHr != null || m.kind == engine.RunMomentKind.easy;
    final values = [
      for (final s in splits) hr ? s.avgHr : s.movingPaceSecPerKm,
    ];
    final zone = m.zone ?? (m.kind == engine.RunMomentKind.easy ? 2 : null);
    final zones = facts.zones;
    final band = !hr || zone == null || zones == null
        ? null
        : (low: zones.bottom(zone).ceil(), high: zones.top(zone));
    final known = [for (final v in values) ?v];
    var lo = known.reduce(math.min), hi = known.reduce(math.max);
    if (band != null) {
      lo = math.min(lo, band.low.toDouble());
      hi = math.max(hi, (band.high ?? band.low).toDouble());
    }
    // A few seconds or beats never look like a cliff.
    final least = hr ? 20.0 : 40.0;
    final pad = math.max((hi - lo) * 0.12, (least - (hi - lo)) / 2);
    lo -= pad;
    hi += pad;
    // Faster is higher.
    double at(num v) => hr ? (hi - v) / (hi - lo) : (v - lo) / (hi - lo);
    final color = zone == null || !hr
        ? t.inkPrimary
        : HrZones.distribution(zone, brightness);
    final step = splits.length <= 7 ? 1 : (splits.length / 5).ceil();
    final stops = splits.any((s) => s.seconds.paused > 0);
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    bool lit(int i) => i >= m.from && i <= m.to;
    // Every split's text when there is room, else every few, the last always.
    bool shown(int i) => (splits.length - 1 - i) % step == 0;
    final axis = band == null ? 0.0 : scaler.scale(28);
    final unit = facts.splitUnits == Units.mi ? 'Mi' : 'Km';

    Widget row(String Function(int i) text, {Color? ink}) => Row(
      children: [
        for (var i = 0; i < splits.length; i++)
          Expanded(
            flex: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: step > 1
                  // Room of its own: the columns are narrower than the text.
                  ? SizedBox(
                      height: scaler.scale(18),
                      child: !shown(i)
                          ? null
                          : OverflowBox(
                              maxWidth: double.infinity,
                              // Centred, the end ones would run over the edge.
                              alignment: i == splits.length - 1
                                  ? Alignment.centerRight
                                  : i == 0
                                  ? Alignment.centerLeft
                                  : Alignment.center,
                              child: Text(
                                text(i),
                                softWrap: false,
                                style: small.copyWith(
                                  color: ink ?? (lit(i) ? t.inkPrimary : null),
                                  fontWeight: lit(i) ? FontWeight.w700 : null,
                                ),
                              ),
                            ),
                    )
                  : SizedBox(
                      height: scaler.scale(18),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          text(i),
                          style: small.copyWith(
                            color: ink ?? (lit(i) ? t.inkPrimary : null),
                            fontWeight: lit(i) ? FontWeight.w700 : null,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
      ],
    );

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [
        hr ? 'Heart rate and pace by split' : 'Pace by split',
        for (final (i, s) in splits.indexed)
          '$unit ${i + 1}, ${paceWords(s.movingPaceSecPerKm!, units)}'
              '${hr && s.avgHr != null ? ', ${s.avgHr!.round()} beats per minute' : ''}'
              '${s.seconds.paused > 0 ? ', ${Fmt.clock(s.seconds.paused * 1000)} paused' : ''}',
      ].join('. '),
      child: Column(
        key: const ValueKey('run-moment-chart'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              hr
                  ? 'Pace, and heart rate as the line'
                  : 'Pace, faster is higher',
              if (step > 1) 'by ${unit == 'Mi' ? 'mile' : 'km'}',
            ].join(', '),
            style: small.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: Space.x8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (band != null)
                SizedBox(
                  width: axis,
                  height: _height + scaler.scale(18) + Space.x4,
                  child: Stack(
                    children: [
                      for (final v in [?band.high, band.low])
                        Positioned(
                          left: 0,
                          top:
                              scaler.scale(18) +
                              Space.x4 +
                              at(v) * _height -
                              scaler.scale(9),
                          child: Text(
                            '$v',
                            style: small.copyWith(
                              color: HrZones.text(zone!, brightness),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Row(
                        children: [
                          for (var i = 0; i < splits.length; i++)
                            Expanded(
                              child: ColoredBox(
                                color: lit(i) && m.from > 0
                                    ? color.withValues(alpha: 0.10)
                                    : Ledger.card,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Column(
                      children: [
                        row(
                          (i) => splitPace(splits[i], facts.splitUnits, units),
                        ),
                        const SizedBox(height: Space.x4),
                        SizedBox(
                          height: _height,
                          width: double.infinity,
                          child: CustomPaint(
                            painter: _LinePainter(
                              ys: [
                                for (final v in values)
                                  v == null ? null : at(v),
                              ],
                              from: m.from,
                              to: m.to,
                              band: band == null
                                  ? null
                                  : (at(band.high ?? hi), at(band.low)),
                              color: color,
                              ink: t.inkSecondary,
                              ground: Ledger.card,
                            ),
                          ),
                        ),
                        const SizedBox(height: Space.x4),
                        row((i) => step > 1 ? '${i + 1}' : '$unit ${i + 1}'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Every stop is named, also on a run whose labels are thinned out.
          if (stops) ...[
            const SizedBox(height: Space.x8),
            Text(
              [
                'Paused: ',
                [
                  for (final (i, s) in splits.indexed)
                    if (s.seconds.paused > 0)
                      '${Fmt.clock(s.seconds.paused * 1000)} in '
                          '${unit.toLowerCase()} ${i + 1}',
                ].join(', '),
              ].join(),
              key: const ValueKey('run-moment-stops'),
              style: small.copyWith(
                color: t.semWarn,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.ys,
    required this.from,
    required this.to,
    required this.band,
    required this.color,
    required this.ink,
    required this.ground,
  });

  /// 0 at the top to 1; null breaks the line.
  final List<double?> ys;
  final int from;
  final int to;
  final (double, double)? band;
  final Color color;
  final Color ink;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    if (band case (final top, final low)) {
      final edge = Paint()
        ..color = color.withValues(alpha: 0.5)
        ..strokeWidth = 1;
      canvas
        ..drawRect(
          Rect.fromLTRB(0, top * size.height, size.width, low * size.height),
          Paint()..color = color.withValues(alpha: 0.10),
        )
        ..drawLine(
          Offset(0, top * size.height),
          Offset(size.width, top * size.height),
          edge,
        )
        ..drawLine(
          Offset(0, low * size.height),
          Offset(size.width, low * size.height),
          edge,
        );
    }
    final w = size.width / ys.length;
    Offset? p(int i) =>
        ys[i] == null ? null : Offset((i + 0.5) * w, ys[i]! * size.height);
    for (var i = 1; i < ys.length; i++) {
      final a = p(i - 1), b = p(i);
      if (a == null || b == null) continue;
      final proof = i > from && i <= to;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = proof ? color : ink
          ..strokeWidth = proof ? 6 : 2
          ..strokeCap = StrokeCap.round,
      );
    }
    final r = math.min(5.0, w * 0.3);
    for (var i = 0; i < ys.length; i++) {
      final c = p(i);
      if (c == null) continue;
      final proof = i >= from && i <= to;
      canvas
        ..drawCircle(c, r, Paint()..color = proof ? color : ink)
        ..drawCircle(c, r * 0.5, Paint()..color = proof ? color : ground);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => true;
}

/// Distance, time and pace; the heart rate and the load; the session it
/// ticked; the week.
class _Numbers extends StatelessWidget {
  const _Numbers({
    required this.detail,
    required this.facts,
    required this.units,
  });
  final RunDetail detail;
  final RunMomentFacts facts;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final strong = RunSoloType.body15.copyWith(
      color: t.inkPrimary,
      fontWeight: FontWeight.w700,
    );
    final avgHr = detail.analysis.freeRun.avgHr;
    final plan = facts.plan;
    final plans = AppServices.of(context).plans.plan;
    Widget line(String left, {String? right, String? under, Key? key}) =>
        Padding(
          key: key,
          padding: const EdgeInsets.symmetric(vertical: Space.x12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: Space.x12,
                children: [
                  Text(left, style: strong),
                  if (right != null) Text(right, style: strong),
                ],
              ),
              if (under != null) Text(under, style: small),
            ],
          ),
        );
    final zones = facts.zones == null
        ? const <String>[]
        : [
            for (final z in [1, 2, 3, 4, 5])
              if (facts.zoneSeconds[z] > 0)
                'Z$z ${Fmt.clock(facts.zoneSeconds[z] * 1000)}',
          ];
    final rows = [
      if (avgHr != null || facts.load != null)
        line(
          avgHr == null ? 'This run' : 'Average ${avgHr.round()} bpm',
          right: facts.load == null ? null : '${facts.load} load',
          under: zones.isEmpty ? null : zones.join(' · '),
        ),
      if (plan != null && plans != null)
        line(
          'Week ${plan.session.week}: ${plan.session.name} '
          '${plan.eased ? 'eased' : 'done'}',
          key: const ValueKey('run-moment-plan'),
          under:
              '${plan.counted} of ${plan.total} counted in your '
              '${plans.lane.name} block',
        ),
      if (facts.weekLoad != null)
        line(
          '${facts.weekLoad} load so far this week',
          key: const ValueKey('run-moment-week'),
          under: 'Your runs only.',
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in [
              ('distance', Fmt.distance(detail.run.distanceM, units)),
              ('moving', Fmt.clock(facts.clock.seconds.moving * 1000)),
              (
                'avg pace',
                Fmt.paceUnit(movingAverageOf(detail, facts.clock), units),
              ),
            ]) ...[
              if (label != 'distance') const SizedBox(width: Space.x12),
              Expanded(
                child: StatTile(label: label, value: value, size: 24),
              ),
            ],
          ],
        ),
        if (rows.isNotEmpty) const SizedBox(height: Space.x4),
        for (final r in rows) ...[Divider(height: 1, color: t.lineHair), r],
      ],
    );
  }
}
