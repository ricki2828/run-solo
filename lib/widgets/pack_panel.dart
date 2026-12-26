import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/format.dart';
import '../platform/gateway.dart';
import '../state/pack_norms.dart';
import '../state/progress/progress_build.dart' show fmtDuration;
import '../state/progress_snapshot.dart';
import '../theme/hero_colour.dart';
import '../theme/lanes.dart';
import '../theme/ledger_tokens.dart';
import '../theme/pack_look.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import 'rolling_number.dart';

/// Progress top hero cluster (Option A redesign):
/// - Violet Age-Band Standing card (no "5K PACE" top tab bar)
/// - 2-up Cobalt Streak & Teal Last Week compact tiles right underneath, each
///   tappable to open a full-chart modal bottom sheet (P1 + P4).
class PackPanel extends StatelessWidget {
  const PackPanel({
    super.key,
    required this.snapshot,
    this.units = Units.km,
    this.onOpenSettings,
    this.onShare,
    this.loaded = true,
  });

  /// False until the runs are read: no day-one art on a guess.
  final bool loaded;

  final ProgressSnapshot snapshot;

  /// Display units. The norms stay per-km inside; only the text converts.
  final Units units;

  /// Opens Settings, for the "add your age" prompt.
  final VoidCallback? onOpenSettings;

  /// Shares the pack band as a card. Null hides the button; the caller
  /// passes it only when there is a pack to share.
  final VoidCallback? onShare;

  bool get _showRhythm =>
      snapshot.pack != null ||
      snapshot.runCount > 0 ||
      snapshot.streak.weeks > 0 ||
      snapshot.story != null;

  void _openStreakSheet(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: t.bgBase,
      builder: (ctx) => Padding(
        key: const ValueKey('progress-streak-sheet'),
        padding: const EdgeInsets.fromLTRB(
          Space.screenGutter,
          0,
          Space.screenGutter,
          Space.x24,
        ),
        child: SingleChildScrollView(
          child: Container(
            key: const ValueKey('streak-sheet-card'),
            width: double.infinity,
            padding: const EdgeInsets.all(Space.x16),
            decoration: BoxDecoration(
              color: HeroColour.cobalt,
              borderRadius: BorderRadius.circular(SupremeShapes.rLg),
            ),
            child: _Consistency(streak: snapshot.streak),
          ),
        ),
      ),
    );
  }

  void _openDistanceSheet(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: t.bgBase,
      builder: (ctx) => Padding(
        key: const ValueKey('progress-distance-sheet'),
        padding: const EdgeInsets.fromLTRB(
          Space.screenGutter,
          0,
          Space.screenGutter,
          Space.x24,
        ),
        child: SingleChildScrollView(
          child: Container(
            key: const ValueKey('distance-sheet-card'),
            width: double.infinity,
            padding: const EdgeInsets.all(Space.x16),
            decoration: BoxDecoration(
              color: HeroColour.teal,
              borderRadius: BorderRadius.circular(SupremeShapes.rLg),
            ),
            child: _Distance(story: snapshot.story, units: units),
          ),
        ),
      ),
    );
  }

  void _openPackTableSheet(BuildContext context, PackStanding pack) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: t.bgBase,
      builder: (ctx) => Padding(
        key: const ValueKey('progress-pack-sheet'),
        padding: const EdgeInsets.fromLTRB(
          Space.screenGutter,
          0,
          Space.screenGutter,
          Space.x24,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${pack.band} · 5K AGE NORMS',
                style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
              ),
              _Provenance(pack: pack, units: units, color: t.inkSecondary),
              const SizedBox(height: Space.x8),
              _RefTable(pack: pack, units: units),
              if (onShare != null) ...[
                const SizedBox(height: Space.x12),
                OutlinedButton(
                  style: ledgerSecondary(t),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    onShare!();
                  },
                  child: const Text('SHARE MY PACK'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pack = snapshot.pack;
    return Column(
      key: const ValueKey('pack-panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          key: const ValueKey('pack-card'),
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: HeroColour.violet,
            borderRadius: BorderRadius.circular(SupremeShapes.rLg),
          ),
          child: pack == null
              ? Padding(
                  padding: const EdgeInsets.all(Space.x16),
                  child: _NoPack(
                    loaded: loaded,
                    snapshot: snapshot,
                    onOpenSettings: onOpenSettings,
                  ),
                )
              : Semantics(
                  button: true,
                  label:
                      '${pack.band} 5K age norms. Tap to open pace bands table.',
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: () => _openPackTableSheet(context, pack),
                      child: Padding(
                        padding: const EdgeInsets.all(Space.x16),
                        child: _Pace(
                          snapshot: snapshot,
                          pack: pack,
                          units: units,
                          onShare: onShare,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
        if (_showRhythm) ...[
          const SizedBox(height: Space.x12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _CompactStreakTile(
                    streak: snapshot.streak,
                    onTap: () => _openStreakSheet(context),
                  ),
                ),
                const SizedBox(width: Space.x12),
                Expanded(
                  child: _CompactDistanceTile(
                    story: snapshot.story,
                    units: units,
                    onTap: () => _openDistanceSheet(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

double _panelRadius(RunSoloTokens t) =>
    onLedger(t) ? Ledger.radiusCard : Radii.card;

class _Eyebrow extends StatelessWidget {
  const _Eyebrow(this.text, {this.tag});
  final String text;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: RunSoloType.kicker.copyWith(color: HeroColour.onField),
          ),
        ),
        if (tag != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: HeroColour.lime,
              borderRadius: BorderRadius.circular(SupremeShapes.rPill),
            ),
            child: Text(
              tag!,
              style: RunSoloType.micro11.copyWith(
                color: HeroColour.onLime,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}

TextStyle _bigStyle(RunSoloTokens t) =>
    RunSoloType.display44.copyWith(color: HeroColour.onField, height: 0.95);

String _statement(int percentile) {
  if (percentile >= 75) return 'YOU ARE IN THE FAST QUARTER';
  if (percentile >= 50) return 'YOU ARE IN THE FAST HALF';
  final n = percentile ~/ 10;
  if (n == 0) return 'EVERY PACK STARTS SOMEWHERE';
  // The break keeps "4 IN 10" together instead of orphaning the 10.
  return 'FASTER THAN\n$n IN 10';
}

class _Pace extends StatelessWidget {
  const _Pace({
    required this.snapshot,
    required this.pack,
    required this.units,
    this.onShare,
  });
  final ProgressSnapshot snapshot;
  final PackStanding pack;
  final Units units;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final female = PackNorms.isFemaleBand(pack.band);
    String pace(int p) =>
        Fmt.paceUnit(PackNorms.paceSecPerKm(p, female: female), units);
    final lvl = snapshot.level;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Eyebrow(
          '${pack.band} · 5K AGE NORMS',
          tag: lvl.calibrating ? 'CALIBRATING' : 'LEVEL ${lvl.level}',
        ),
        const SizedBox(height: Space.x8),
        RollingText(
          _statement(pack.percentile),
          textKey: const ValueKey('pack-statement'),
          style: _bigStyle(t),
          fromZero: true,
        ),
        const SizedBox(height: Space.x12),
        _Histogram(histogram: pack.histogram, youBin: pack.youBin),
        const SizedBox(height: Space.x8),
        Text(
          '5K PACE · SLOWER → FASTER',
          key: const ValueKey('pack-axis'),
          style: RunSoloType.micro11.copyWith(color: PackLook.onVioletSoft),
        ),
        const SizedBox(height: Space.x4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final p in [10, 50, 90])
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    pace(p),
                    style: RunSoloType.label13.copyWith(
                      color: HeroColour.onField,
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (lvl.level > 0 || lvl.ageGradePct != null) ...[
          const SizedBox(height: Space.x8),
          Text(
            [
              if (lvl.level > 0) 'Level ${lvl.level}',
              if (lvl.ageGradePct case final g?) 'Age grade ${g.round()}%',
            ].join(' · '),
            key: const ValueKey('pack-level-line'),
            style: RunSoloType.body15.copyWith(
              color: HeroColour.onField,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        _Provenance(
          pack: pack,
          units: units,
          color: PackLook.onViolet,
          topGap: Space.x12,
        ),
        const SizedBox(height: Space.x12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Published norms · Tap for bands',
                style: RunSoloType.label13.copyWith(color: HeroColour.onField),
              ),
            ),
            if (onShare != null) ...[
              const SizedBox(width: Space.x8),
              Semantics(
                button: true,
                label: 'Share my pack',
                child: InkWell(
                  key: const ValueKey('share-pack'),
                  onTap: onShare,
                  borderRadius: BorderRadius.circular(SupremeShapes.rPill),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: HeroColour.panel,
                          borderRadius: BorderRadius.circular(
                            SupremeShapes.rPill,
                          ),
                        ),
                        child: Text(
                          'Share pack ↗',
                          style: RunSoloType.label13.copyWith(
                            color: HeroColour.onField,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _Histogram extends StatelessWidget {
  const _Histogram({required this.histogram, required this.youBin});
  final List<double> histogram;
  final int youBin;

  @override
  Widget build(BuildContext context) {
    final peak = histogram.fold<double>(0.01, (m, v) => v > m ? v : m);
    return Container(
      key: const ValueKey('pack-histogram'),
      padding: const EdgeInsets.fromLTRB(
        Space.x8,
        Space.x12,
        Space.x8,
        Space.x8,
      ),
      decoration: BoxDecoration(
        color: HeroColour.panel,
        borderRadius: BorderRadius.circular(Radii.button),
      ),
      child: SizedBox(
        height: 82,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < histogram.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (i == youBin)
                        SizedBox(
                          height: 18,
                          child: OverflowBox(
                            maxWidth: 44,
                            maxHeight: 18,
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 3),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: HeroColour.lime,
                                borderRadius: BorderRadius.circular(
                                  SupremeShapes.rPill,
                                ),
                              ),
                              child: Text(
                                'YOU',
                                maxLines: 1,
                                softWrap: false,
                                textScaler: TextScaler.noScaling,
                                style: RunSoloType.micro11.copyWith(
                                  fontSize: 10,
                                  color: HeroColour.onLime,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Container(
                        height: 6 + 52 * (histogram[i] / peak),
                        decoration: BoxDecoration(
                          color: i == youBin
                              ? HeroColour.lime
                              : HeroColour.mark,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact Cobalt Streak tile on Overview; tapping opens the full 8-week sheet.
class _CompactStreakTile extends StatelessWidget {
  const _CompactStreakTile({required this.streak, required this.onTap});
  final WeeklyStreak streak;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final weeks = streak.weeks;
    final freezes = streak.freezesReady;
    final last = streak.recent.length - 1;
    return Semantics(
      button: true,
      label:
          'Streak: $weeks ${weeks == 1 ? 'week' : 'weeks'}. '
          '$freezes freeze${freezes == 1 ? '' : 's'} ready. Tap for 8-week chart.',
      excludeSemantics: true,
      child: Material(
        color: HeroColour.cobalt,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('progress-streak-tile'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'STREAK',
                          maxLines: 1,
                          style: RunSoloType.kicker.copyWith(
                            color: HeroColour.onField,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      flex: 0,
                      child: Text(
                        '8 wks ›',
                        maxLines: 1,
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.3),
                        style: RunSoloType.micro11.copyWith(
                          color: HeroColour.onField,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.x4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$weeks ${weeks == 1 ? 'wk' : 'wks'}',
                    maxLines: 1,
                    style: RunSoloType.display44.copyWith(
                      fontSize: 38,
                      color: HeroColour.onField,
                    ),
                  ),
                ),
                const SizedBox(height: Space.x8),
                SizedBox(
                  height: 24,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < streak.recent.length; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 1.5,
                            ),
                            child: _WeekBar(
                              week: streak.recent[i],
                              current: i == last,
                              compact: true,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.x8),
                Text(
                  '$freezes freeze${freezes == 1 ? '' : 's'} ready',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RunSoloType.label13.copyWith(
                    color: HeroColour.onField,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact Teal Last Week Distance tile on Overview; tapping opens the full
/// 7-day breakdown sheet.
class _CompactDistanceTile extends StatelessWidget {
  const _CompactDistanceTile({
    required this.story,
    required this.units,
    required this.onTap,
  });
  final WeeklyStory? story;
  final Units units;
  final VoidCallback onTap;

  static const _shortDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final s = story;
    final big = s == null ? '—' : Fmt.distance1(s.km * 1000, units);
    final peak = s == null
        ? 1.0
        : s.dailyKm.fold<double>(1, (m, v) => v > m ? v : m);
    final longest = s == null
        ? -1
        : s.dailyKm.indexOf(s.dailyKm.fold<double>(0, (m, v) => v > m ? v : m));
    final hasRuns = s != null && s.dailyKm.any((k) => k > 0);
    final sub = s == null
        ? 'First full week'
        : hasRuns && longest >= 0 && longest < _shortDays.length
        ? '${s.runs} ${s.runs == 1 ? 'run' : 'runs'} · ${_shortDays[longest]} ${Fmt.distance1(s.dailyKm[longest] * 1000, units)}'
        : '${s.runs} ${s.runs == 1 ? 'run' : 'runs'}';

    return Semantics(
      button: true,
      label: 'Last week: $big. $sub. Tap for 7-day chart.',
      excludeSemantics: true,
      child: Material(
        color: HeroColour.teal,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('progress-distance-tile'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'LAST WEEK',
                          maxLines: 1,
                          style: RunSoloType.kicker.copyWith(
                            color: HeroColour.onField,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      flex: 0,
                      child: Text(
                        '7 days ›',
                        maxLines: 1,
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.3),
                        style: RunSoloType.micro11.copyWith(
                          color: HeroColour.onField,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.x4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    big,
                    maxLines: 1,
                    style: RunSoloType.display44.copyWith(
                      fontSize: 38,
                      color: HeroColour.onField,
                    ),
                  ),
                ),
                const SizedBox(height: Space.x8),
                SizedBox(
                  height: 24,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 1.5,
                            ),
                            child: Container(
                              height:
                                  s == null ||
                                      i >= s.dailyKm.length ||
                                      s.dailyKm[i] == 0
                                  ? 4
                                  : 4 + 20 * s.dailyKm[i] / peak,
                              decoration: BoxDecoration(
                                color:
                                    s == null ||
                                        i >= s.dailyKm.length ||
                                        s.dailyKm[i] == 0
                                    ? HeroColour.mark
                                    : (i == longest
                                          ? HeroColour.lime
                                          : HeroColour.onField),
                                borderRadius: BorderRadius.circular(2.5),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.x8),
                Text(
                  sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RunSoloType.label13.copyWith(
                    color: HeroColour.onField,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "From your 5K · 19 Dec" over "23:01 · 21:44 true · 4:21 /km": the run
/// behind the pack standing, so the card never reads as a guess. Nothing for a
/// standing with no source (older fixtures).
class _Provenance extends StatelessWidget {
  const _Provenance({
    required this.pack,
    required this.units,
    required this.color,
    this.topGap = Space.x4,
  });
  final PackStanding pack;
  final Units units;
  final Color color;
  final double topGap;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final src = pack.source;
    final trueMs = pack.fiveKTrueMs;
    if (src == null || trueMs == null) return const SizedBox.shrink();
    final at = pack.at;
    final when = at == null ? '' : ' · ${at.day} ${_months[at.month - 1]}';
    final rawMs = pack.fiveKRawMs;
    // The clock time differs from the True Pace one only on a hilly or hot
    // run; say both then.
    final differs = rawMs != null && (rawMs - trueMs).abs() >= 2000;
    final own = src == '5K' || src == kEventNames.parkrun;
    final time = own
        ? (differs
              ? '${fmtDuration(rawMs)} (${fmtDuration(trueMs)} true)'
              : fmtDuration(trueMs))
        : '5K equivalent ${fmtDuration(trueMs)}';
    final paceText = Fmt.paceUnit(trueMs / 5000, units);
    return Padding(
      padding: EdgeInsets.only(top: topGap),
      child: Text(
        'From your $src$when\n$time · $paceText${differs ? ' true' : ''}',
        key: const ValueKey('pack-source'),
        style: RunSoloType.label13.copyWith(color: color),
      ),
    );
  }
}

class _RefTable extends StatelessWidget {
  const _RefTable({required this.pack, required this.units});
  final PackStanding pack;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final female = PackNorms.isFemaleBand(pack.band);
    String pace(int p) => Fmt.paceUnit(
      PackNorms.paceSecPerKm(p, female: female),
      units,
    ).toUpperCase();
    final rows = [
      ('Top 10% of the pack', pace(90), false),
      ('Top 25%', pace(75), false),
      ('You, this week', pace(pack.percentile), true),
      ('Pack middle', pace(50), false),
    ];
    return Container(
      key: const ValueKey('pack-table'),
      padding: const EdgeInsets.all(Space.x8),
      decoration: BoxDecoration(
        color: t.bgRaised,
        border:
            SupremeTheme.cardBorder(context) ??
            (onLedger(t) ? null : Border.all(color: t.lineHair)),
        borderRadius: BorderRadius.circular(_panelRadius(t)),
      ),
      child: Column(
        children: [
          for (final (label, value, you) in rows)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.x12,
                vertical: Space.x12,
              ),
              decoration: BoxDecoration(
                color: you ? t.inkPrimary : null,
                borderRadius: BorderRadius.circular(Radii.button),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: RunSoloType.body15.copyWith(
                        fontWeight: FontWeight.w600,
                        color: you ? t.bgBase : t.inkPrimary,
                      ),
                    ),
                  ),
                  Text(
                    value,
                    style: RunSoloType.heading19.copyWith(
                      color: you ? t.bgBase : t.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Per-week label under a consistency bar, two short lines: how long ago
/// ("7 wks", "1 wk", "This wk") over what the bar means ("ran", "freeze",
/// "off"). The last bar is this week.
String _weekLabel(int i, List<engine.StreakWeek> recent) {
  final back = recent.length - 1 - i;
  final state = switch (recent[i]) {
    engine.StreakWeek.ran => 'ran',
    engine.StreakWeek.frozen => 'freeze',
    engine.StreakWeek.paused => 'paused',
    engine.StreakWeek.missed => 'off',
  };
  final when = back == 0 ? 'This wk' : '$back ${back == 1 ? 'wk' : 'wks'}';
  return '$when\n$state';
}

class _Consistency extends StatelessWidget {
  const _Consistency({required this.streak});
  final WeeklyStreak streak;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final weeks = streak.weeks;
    final freezes = streak.freezesReady;
    final last = streak.recent.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Eyebrow('CONSISTENCY · LAST 8 WEEKS'),
        const SizedBox(height: Space.x8),
        RollingText(
          weeks == 0
              ? 'ONE RUN STARTS YOUR STREAK'
              : '$weeks ${weeks == 1 ? 'WEEK' : 'WEEKS'} IN A ROW',
          textKey: const ValueKey('pack-statement'),
          style: _bigStyle(t),
          fromZero: true,
        ),
        const SizedBox(height: Space.x16),
        SizedBox(
          height: 72,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < streak.recent.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: _WeekBar(week: streak.recent[i], current: i == last),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.x4),
        Row(
          key: const ValueKey('pack-week-labels'),
          children: [
            for (var i = 0; i < streak.recent.length; i++)
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _weekLabel(i, streak.recent),
                    textAlign: TextAlign.center,
                    textScaler: TextScaler.noScaling,
                    style: RunSoloType.micro11.copyWith(
                      color: HeroColour.onField,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: Space.x8),
        Text(
          'White is a week you ran. A dashed bar is a week a freeze '
          'covered.'
          '${streak.recent.contains(engine.StreakWeek.paused) ? ' A hollow bar is a paused week.' : ''}'
          ' $freezes freeze${freezes == 1 ? '' : 's'} ready.',
          style: RunSoloType.label13.copyWith(color: HeroColour.onField),
        ),
      ],
    );
  }
}

/// One week on the cobalt field: white ran (lime when it is this week), dashed
/// white outline a freeze, solid outline a pause, a faint stub a week off.
class _WeekBar extends StatelessWidget {
  const _WeekBar({
    required this.week,
    required this.current,
    this.compact = false,
  });
  final engine.StreakWeek week;
  final bool current;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final height = compact
        ? switch (week) {
            engine.StreakWeek.ran => 22.0,
            engine.StreakWeek.frozen => 14.0,
            engine.StreakWeek.paused => 10.0,
            engine.StreakWeek.missed => 5.0,
          }
        : switch (week) {
            engine.StreakWeek.ran => 72.0,
            engine.StreakWeek.frozen => 40.0,
            engine.StreakWeek.paused => 24.0,
            engine.StreakWeek.missed => 10.0,
          };
    final radius = BorderRadius.circular(compact ? 2.5 : 4);
    return switch (week) {
      engine.StreakWeek.frozen => CustomPaint(
        size: Size.fromHeight(height),
        painter: _DashedOutline(color: HeroColour.onField, radius: radius),
      ),
      engine.StreakWeek.paused => Container(
        height: height,
        decoration: BoxDecoration(
          border: Border.all(color: HeroColour.mark, width: compact ? 1.5 : 2),
          borderRadius: radius,
        ),
      ),
      engine.StreakWeek.missed => Container(
        height: height,
        decoration: BoxDecoration(color: HeroColour.mark, borderRadius: radius),
      ),
      engine.StreakWeek.ran => Container(
        height: height,
        decoration: BoxDecoration(
          color: current ? HeroColour.lime : HeroColour.onField,
          borderRadius: radius,
        ),
      ),
    };
  }
}

/// A 2 dp dashed rounded outline (a freeze week).
class _DashedOutline extends CustomPainter {
  const _DashedOutline({required this.color, required this.radius});
  final Color color;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    const dash = 5.0;
    const gap = 4.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path()
      ..addRRect(radius.toRRect((Offset.zero & size).deflate(1)));
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += dash + gap) {
        canvas.drawPath(metric.extractPath(d, d + dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutline old) =>
      old.color != color || old.radius != radius;
}

class _Distance extends StatelessWidget {
  const _Distance({required this.story, required this.units});
  final WeeklyStory? story;
  final Units units;

  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final s = story;
    if (s == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Eyebrow('DISTANCE · LAST WEEK'),
          const SizedBox(height: Space.x8),
          Text(
            'YOUR FIRST FULL WEEK LANDS HERE',
            key: const ValueKey('pack-statement'),
            style: _bigStyle(t),
          ),
          const SizedBox(height: Space.x8),
          Text(
            'Finish a Monday to Sunday week and you get the total and the '
            'day by day shape of it.',
            style: RunSoloType.body15.copyWith(color: HeroColour.onField),
          ),
        ],
      );
    }
    final peak = s.dailyKm.fold<double>(1, (m, v) => v > m ? v : m);
    final longest = s.dailyKm.indexOf(
      s.dailyKm.fold<double>(0, (m, v) => v > m ? v : m),
    );
    final hasRuns = s.dailyKm.any((k) => k > 0);
    const days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    String dayLabel(double km) {
      final v = units == Units.mi
          ? km * 1000 / engine.PaceFormat.metresPerMile
          : km;
      return v.toStringAsFixed(1);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Eyebrow('DISTANCE · LAST WEEK'),
        const SizedBox(height: Space.x8),
        RollingText(
          '${Fmt.distance1(s.km * 1000, units).toUpperCase()} IN ${s.runs} '
          '${s.runs == 1 ? 'RUN' : 'RUNS'}',
          textKey: const ValueKey('pack-statement'),
          style: _bigStyle(t),
          fromZero: true,
        ),
        const SizedBox(height: Space.x16),
        SizedBox(
          height: 96 + 16,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < s.dailyKm.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: 16,
                          child: Text(
                            s.dailyKm[i] == 0 ? '0' : dayLabel(s.dailyKm[i]),
                            maxLines: 1,
                            textScaler: TextScaler.noScaling,
                            style: RunSoloType.micro11.copyWith(
                              color: HeroColour.onField,
                            ),
                          ),
                        ),
                        Container(
                          height: s.dailyKm[i] == 0
                              ? 6
                              : 6 + 90 * s.dailyKm[i] / peak,
                          decoration: BoxDecoration(
                            color: s.dailyKm[i] == 0
                                ? HeroColour.mark
                                : (i == longest
                                      ? HeroColour.lime
                                      : HeroColour.onField),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.x4),
        Row(
          children: [
            for (final d in days)
              Expanded(
                child: Text(
                  d,
                  textAlign: TextAlign.center,
                  style: RunSoloType.micro11.copyWith(
                    color: HeroColour.onField,
                  ),
                ),
              ),
          ],
        ),
        if (hasRuns && s.dailyKm.length == _weekdays.length) ...[
          const SizedBox(height: Space.x8),
          Text(
            'Your longest day was ${_weekdays[longest]}: '
            '${Fmt.distance1(s.dailyKm[longest] * 1000, units)}.',
            key: const ValueKey('pack-longest-day'),
            style: RunSoloType.label13.copyWith(color: HeroColour.onField),
          ),
        ],
      ],
    );
  }
}

/// Day 1, or a runner the app cannot place yet: still coloured, and it says
/// what the first runs unlock.
class _NoPack extends StatelessWidget {
  const _NoPack({
    required this.snapshot,
    required this.loaded,
    this.onOpenSettings,
  });
  final bool loaded;
  final ProgressSnapshot snapshot;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final ran = snapshot.runCount > 0;
    final needsHard = snapshot.needsHardEffort;
    const rows = [
      (
        engine.IdentityLane.aerobic,
        'AEROBIC',
        'A hard effort starts your number',
      ),
      (engine.IdentityLane.speed, 'SPEED', 'One interval session unlocks it'),
      (engine.IdentityLane.mid, 'MID', 'A clean 5K or 10K effort'),
      (engine.IdentityLane.long, 'LONG', 'A 15K or longer run'),
    ];
    return Column(
      key: const ValueKey('pack-empty'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (loaded && !ran) ...[
          Image.asset(
            'assets/art/run_mascot_ready.webp',
            key: const ValueKey('pack-panel-mascot'),
            width: 96,
            height: 96,
            excludeFromSemantics: true,
          ),
          const SizedBox(height: Space.x8),
        ],
        const _Eyebrow('YOUR AGE BAND · FROM RUN 1'),
        const SizedBox(height: Space.x8),
        Text(
          needsHard
              ? 'DO A HARD EFFORT TO SEE YOUR AGE NORMS'
              : ran
              ? 'YOUR SPOT SHOWS SOON'
              : 'YOUR PACK STARTS WITH RUN 1',
          key: const ValueKey('pack-statement'),
          style: _bigStyle(t),
        ),
        const SizedBox(height: Space.x8),
        if (needsHard)
          Text(
            'Easy runs never place you. A 5K, a Cooper test or a hard '
            'interval session does.',
            key: const ValueKey('pack-needs-hard'),
            style: RunSoloType.body15.copyWith(color: PackLook.onVioletSoft),
          )
        else if (ran)
          InkWell(
            key: const ValueKey('pack-profile'),
            onTap: onOpenSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.x8),
              child: Text(
                'Add your sex and birth year in Settings so we can place '
                'you in your age band.',
                style: RunSoloType.body15.copyWith(
                  color: PackLook.onViolet,
                  decoration: TextDecoration.underline,
                  decorationColor: PackLook.onViolet,
                ),
              ),
            ),
          )
        else
          Text(
            'These unlock as you complete runs.',
            style: RunSoloType.body15.copyWith(color: PackLook.onVioletSoft),
          ),
        const SizedBox(height: Space.x12),
        for (final (lane, name, line) in rows) ...[
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.x12,
              vertical: Space.x12,
            ),
            decoration: BoxDecoration(
              color: t.laneFill(lane),
              borderRadius: BorderRadius.circular(Radii.button),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 84,
                  child: Text(
                    name,
                    style: RunSoloType.heading19.copyWith(
                      color: readableOn(t.laneFill(lane)),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    line,
                    style: RunSoloType.body15.copyWith(
                      color: readableOn(t.laneFill(lane)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.x8),
        ],
        Text(
          'FIRSTS ${snapshot.firstsDone} OF $kFirstsTotal',
          style: RunSoloType.micro11.copyWith(color: PackLook.onViolet),
        ),
      ],
    );
  }
}
