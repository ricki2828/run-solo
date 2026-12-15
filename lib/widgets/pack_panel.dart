import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../platform/gateway.dart';
import '../state/pack_norms.dart';
import '../state/progress_snapshot.dart';
import '../theme/hero_colour.dart';
import '../theme/lanes.dart';
import '../theme/ledger_tokens.dart';
import '../theme/pack_look.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';

/// "Your pack" (direction B): the runner's age band drawn from published
/// norms. Filter chips pick the lane of evidence; the pace chip carries the
/// histogram, the YOU marker and the band reference paces.
class PackPanel extends StatefulWidget {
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

  @override
  State<PackPanel> createState() => _PackPanelState();
}

class _PackPanelState extends State<PackPanel> {
  int _chip = 0;

  /// Short enough for one row of three at 360 (UI review 24-Oct #17).
  static const _labels = ['5K PACE', 'STREAK', 'DISTANCE'];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final snap = widget.snapshot;
    final pack = snap.pack;
    return Column(
      key: const ValueKey('pack-panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'YOUR PACK',
          style: RunSoloType.title28.copyWith(color: t.inkPrimary),
        ),
        const SizedBox(height: Space.x12),
        _Segments(
          labels: _labels,
          selected: _chip,
          selectedFill: _fieldColour(_chip),
          onSelect: (i) => setState(() => _chip = i),
        ),
        const SizedBox(height: Space.x16),
        Container(
          key: const ValueKey('pack-card'),
          width: double.infinity,
          padding: const EdgeInsets.all(Space.x16),
          clipBehavior: Clip.antiAlias,
          // Each card floods with the colour of what it means (direction A,
          // 14-Dec-2026): violet pack standing, cobalt effort repeated, teal
          // distance banked.
          decoration: BoxDecoration(
            color: _fieldColour(_chip),
            borderRadius: BorderRadius.circular(SupremeShapes.rLg),
          ),
          child: switch (_chip) {
            1 => _Consistency(streak: snap.streak),
            2 => _Distance(story: snap.story, units: widget.units),
            _ =>
              pack == null
                  ? _NoPack(
                      loaded: widget.loaded,
                      snapshot: snap,
                      onOpenSettings: widget.onOpenSettings,
                    )
                  : _Pace(snapshot: snap, pack: pack, units: widget.units),
          },
        ),
        if (_chip == 0 && pack != null) ...[
          const SizedBox(height: Space.x12),
          _RefTable(pack: pack, units: widget.units),
          if (widget.onShare != null) ...[
            const SizedBox(height: Space.x12),
            OutlinedButton(
              key: const ValueKey('share-pack'),
              style: ledgerSecondary(t),
              onPressed: widget.onShare,
              child: const Text('SHARE MY PACK'),
            ),
          ],
        ],
        const SizedBox(height: Space.x12),
        Text(
          'Comparisons use published norms for your age band, never other '
          'runners. Names and routes are never shown, and your runs stay on '
          'your phone.',
          key: const ValueKey('pack-footnote'),
          textAlign: TextAlign.center,
          style: RunSoloType.label13.copyWith(color: t.inkSecondary),
        ),
      ],
    );
  }
}

/// The field of each Progress card: pace violet, streak cobalt, distance teal.
Color _fieldColour(int chip) => switch (chip) {
  1 => HeroColour.cobalt,
  2 => HeroColour.teal,
  _ => HeroColour.violet,
};

/// A numeral ghosted behind the corner of a field: decoration only, so it is
/// out of semantics and does not grow with the text size.
Widget _ghost(String numeral) => Positioned(
  right: -Space.x32,
  bottom: -Space.x32,
  child: ExcludeSemantics(
    child: Text(
      numeral,
      key: const ValueKey('pack-ghost'),
      softWrap: false,
      textScaler: TextScaler.noScaling,
      style: RunSoloType.display96.copyWith(
        fontSize: 220,
        color: HeroColour.ghost,
      ),
    ),
  ),
);

double _panelRadius(RunSoloTokens t) =>
    onLedger(t) ? Ledger.radiusCard : Radii.card;

/// Tags and empty bars on the panel: one step off its fill.
Color _onPanel(RunSoloTokens t) => onLedger(t) ? t.bgSunken : t.bgRaised;

class _Eyebrow extends StatelessWidget {
  const _Eyebrow(this.text, {this.tag, this.onViolet = false});
  final String text;
  final String? tag;

  /// On the violet pack field: white type, a white tag.
  final bool onViolet;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: RunSoloType.micro11.copyWith(
              color: onViolet ? PackLook.onViolet : t.inkPrimary,
            ),
          ),
        ),
        if (tag != null)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.x8,
              vertical: Space.x4,
            ),
            decoration: BoxDecoration(
              color: onViolet ? PackLook.onViolet : _onPanel(t),
              borderRadius: BorderRadius.circular(Radii.pill),
            ),
            child: Text(
              tag!,
              style: RunSoloType.micro11.copyWith(
                color: onViolet ? PackLook.violet : t.inkPrimary,
              ),
            ),
          ),
      ],
    );
  }
}

TextStyle _bigStyle(RunSoloTokens t, {bool onViolet = false}) => RunSoloType
    .display44
    .copyWith(color: onViolet ? PackLook.onViolet : t.inkPrimary, height: 0.95);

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
  });
  final ProgressSnapshot snapshot;
  final PackStanding pack;
  final Units units;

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
          '${pack.band}, AGE NORMS',
          tag: lvl.calibrating ? 'CALIBRATING' : 'LEVEL ${lvl.level}',
          onViolet: true,
        ),
        const SizedBox(height: Space.x8),
        Text(
          _statement(pack.percentile),
          key: const ValueKey('pack-statement'),
          style: _bigStyle(t, onViolet: true),
        ),
        const SizedBox(height: Space.x16),
        _Histogram(
          histogram: pack.histogram,
          youBin: pack.youBin,
          tint: HeroColour.violet,
        ),
        const SizedBox(height: Space.x8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final p in [10, 50, 90])
              Text(
                pace(p),
                style: RunSoloType.label13.copyWith(color: PackLook.onViolet),
              ),
          ],
        ),
      ],
    );
  }
}

class _Histogram extends StatelessWidget {
  const _Histogram({
    required this.histogram,
    required this.youBin,
    required this.tint,
  });
  final List<double> histogram;
  final int youBin;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    const maxH = 110.0;
    const tagW = 44.0;
    const tagH = 22.0;
    double barH(int i) => histogram[i].clamp(0.04, 1.0) * maxH;
    return SizedBox(
      key: const ValueKey('pack-histogram'),
      height: maxH + 28,
      child: LayoutBuilder(
        builder: (context, box) {
          final slot = box.maxWidth / histogram.length;
          final left = ((youBin + 0.5) * slot - tagW / 2).clamp(
            0.0,
            box.maxWidth - tagW,
          );
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < histogram.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: barH(i),
                            decoration: BoxDecoration(
                              // Fast half full white, slow half a step
                              // back, you in lime.
                              color: i == youBin
                                  ? HeroColour.lime
                                  : i >= (histogram.length + 1) ~/ 2
                                  ? HeroColour.onField
                                  : HeroColour.mark,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              // Painted after the bars so a taller neighbour never covers it;
              // the tint border leaves a gap around the tag.
              Positioned(
                left: left,
                bottom: barH(youBin) + 4,
                width: tagW,
                height: tagH,
                child: Container(
                  key: const ValueKey('pack-you'),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: HeroColour.lime,
                    border: Border.all(color: tint, width: 2),
                    borderRadius: BorderRadius.circular(Radii.chip),
                  ),
                  child: Text(
                    'YOU',
                    style: RunSoloType.micro11.copyWith(
                      color: HeroColour.onLime,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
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
/// ("7 wks", "1 wk", "This wk") over what the bar means ("ran", "ice" for a
/// freeze, "off"). The last bar is this week.
String _weekLabel(int i, List<engine.StreakWeek> recent) {
  final back = recent.length - 1 - i;
  final state = switch (recent[i]) {
    engine.StreakWeek.ran => 'ran',
    engine.StreakWeek.frozen => 'ice',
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
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (weeks > 0) _ghost('$weeks'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Eyebrow('CONSISTENCY, LAST 8 WEEKS', onViolet: true),
            const SizedBox(height: Space.x8),
            Text(
              weeks == 0
                  ? 'ONE RUN STARTS YOUR STREAK'
                  : '$weeks ${weeks == 1 ? 'WEEK' : 'WEEKS'} IN A ROW',
              key: const ValueKey('pack-statement'),
              style: _bigStyle(t, onViolet: true),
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
                        child: _WeekBar(
                          week: streak.recent[i],
                          current: i == last,
                        ),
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
                    // Tight tracking and scale-down keep "This wk" on two
                    // lines and stop neighbours touching at 8 bars on 360
                    // wide.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _weekLabel(i, streak.recent),
                        textAlign: TextAlign.center,
                        // Eight columns on 360 cannot grow: at 1.3 the labels
                        // ran together and shrank unevenly.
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
        ),
      ],
    );
  }
}

/// One week on the cobalt field: white ran (lime when it is this week), dashed
/// white outline a freeze, solid outline a pause, a faint stub a week off.
class _WeekBar extends StatelessWidget {
  const _WeekBar({required this.week, required this.current});
  final engine.StreakWeek week;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final height = switch (week) {
      engine.StreakWeek.ran => 72.0,
      engine.StreakWeek.frozen => 40.0,
      engine.StreakWeek.paused => 24.0,
      engine.StreakWeek.missed => 10.0,
    };
    final radius = BorderRadius.circular(4);
    return switch (week) {
      engine.StreakWeek.frozen => CustomPaint(
        size: Size.fromHeight(height),
        painter: _DashedOutline(color: HeroColour.onField, radius: radius),
      ),
      engine.StreakWeek.paused => Container(
        height: height,
        decoration: BoxDecoration(
          border: Border.all(color: HeroColour.mark, width: 2),
          borderRadius: radius,
        ),
      ),
      engine.StreakWeek.missed => Container(
        height: height,
        decoration: BoxDecoration(color: HeroColour.rail, borderRadius: radius),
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
          const _Eyebrow('DISTANCE, LAST WEEK', onViolet: true),
          const SizedBox(height: Space.x8),
          Text(
            'YOUR FIRST FULL WEEK LANDS HERE',
            key: const ValueKey('pack-statement'),
            style: _bigStyle(t, onViolet: true),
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
    // The longest day takes the lime (the first, on a tie).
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

    final totalUnits = units == Units.mi
        ? s.km * 1000 / engine.PaceFormat.metresPerMile
        : s.km;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (hasRuns) _ghost('${totalUnits.floor()}'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Eyebrow('DISTANCE, LAST WEEK', onViolet: true),
            const SizedBox(height: Space.x8),
            Text(
              '${Fmt.distance1(s.km * 1000, units).toUpperCase()} IN ${s.runs} '
              '${s.runs == 1 ? 'RUN' : 'RUNS'}',
              key: const ValueKey('pack-statement'),
              style: _bigStyle(t, onViolet: true),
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
                            // Value label: the day's distance in the runner's
                            // unit.
                            SizedBox(
                              height: 16,
                              child: Text(
                                s.dailyKm[i] == 0 ? '' : dayLabel(s.dailyKm[i]),
                                maxLines: 1,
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
                                    ? HeroColour.rail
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
            if (hasRuns) ...[
              const SizedBox(height: Space.x8),
              Text(
                'Your longest day was ${_weekdays[longest]}: '
                '${Fmt.distance1(s.dailyKm[longest] * 1000, units)}.',
                key: const ValueKey('pack-longest-day'),
                style: RunSoloType.label13.copyWith(color: HeroColour.onField),
              ),
            ],
          ],
        ),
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
    const rows = [
      (
        engine.IdentityLane.aerobic,
        'AEROBIC',
        'Any easy run starts your number',
      ),
      (engine.IdentityLane.speed, 'SPEED', 'One interval session unlocks it'),
      (engine.IdentityLane.mid, 'MID', 'A clean 5K or 10K effort'),
      (engine.IdentityLane.long, 'LONG', 'A 15K or longer run'),
    ];
    return Column(
      key: const ValueKey('pack-empty'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Day one: the mascot, as on Home.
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
        const _Eyebrow('YOUR AGE BAND, FROM RUN 1', onViolet: true),
        const SizedBox(height: Space.x8),
        Text(
          ran ? 'YOUR SPOT SHOWS SOON' : 'YOUR PACK STARTS WITH RUN 1',
          key: const ValueKey('pack-statement'),
          style: _bigStyle(t, onViolet: true),
        ),
        const SizedBox(height: Space.x8),
        if (ran)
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
            'Everyone starts at the same line. Your first runs unlock these.',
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

/// One row of equal segments, 48 dp tall; the selected one is filled ink.
class _Segments extends StatelessWidget {
  const _Segments({
    required this.labels,
    required this.selected,
    required this.onSelect,
    required this.selectedFill,
  });

  final List<String> labels;
  final int selected;

  /// The selected segment takes the colour of the card below it.
  final Color selectedFill;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: t.bgRaised,
        borderRadius: BorderRadius.circular(Radii.chip),
        border: Border.all(
          color: onLedger(t) ? t.bgRaised : t.inkPrimary,
          width: 2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selected,
                child: GestureDetector(
                  key: ValueKey('pack-chip-$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: MotionDurations.quick,
                    alignment: Alignment.center,
                    color: i == selected ? selectedFill : Colors.transparent,
                    child: Text(
                      labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RunSoloType.label13.copyWith(
                        color: i == selected
                            ? HeroColour.onField
                            : t.inkPrimary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
