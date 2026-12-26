import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/format.dart';
import '../state/zone_histogram.dart' show ZoneShares;
import '../theme/theme.dart';
import '../theme/zones.dart';

/// "What counted": where the run's time went. The time in each heart-rate
/// zone it touched, the moving time with no reading, the stops that were left
/// out and any time the recorder was not running, then the sum. Every figure
/// comes from one [engine.RunClock], in whole seconds that add up.
class TimeInZone extends StatelessWidget {
  const TimeInZone({
    super.key,
    required this.clock,
    required this.parts,
    required this.zones,
    required this.maxHrLine,
    this.onPairStrap,
    this.onMaxHrTap,
    this.fill = 1,
  });
  final engine.RunClock clock;

  /// [clock]'s `zoneSeconds`, worked out once: the reveal redraws this.
  final List<int> parts;
  final engine.HrZones zones;

  /// How full the bar is, 0 to 1 (the after-run reveal).
  final double fill;
  final String maxHrLine;

  /// Set when the max HR is the default: [maxHrLine] becomes a link row to
  /// where the runner sets their own, rather than a note on every run.
  final VoidCallback? onMaxHrTap;

  /// Tap on the empty state (a run with no heart rate): the strap setting.
  final VoidCallback? onPairStrap;

  /// "129-142 bpm", "under 129 bpm", "171 bpm and up".
  static String range(engine.HrZones zones, int z) {
    final top = zones.top(z);
    if (z == 1) return 'under ${top! + 1} bpm';
    final lo = zones.bottom(z).ceil();
    return top == null ? '$lo bpm and up' : '$lo-$top bpm';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final brightness = Theme.of(context).brightness;
    final s = clock.seconds;
    final percents = ZoneShares.largestRemainder([
      for (final p in parts) p.toDouble(),
    ], s.moving.toDouble());
    final hasHr = parts.skip(1).any((p) => p > 0);
    final elapsed = Fmt.clock(clock.elapsedMs);
    var most = 1;
    for (var z = 2; z <= 5; z++) {
      if (parts[z] > parts[most]) most = z;
    }
    String pct(int i) => percents[i] == 0 ? '<1%' : '${percents[i]}%';
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final noReading = parts[0] > 0 && hasHr;
    final stops = clock.stops.length;
    final off = [
      if (s.paused > 0) '${Fmt.clock(s.paused * 1000)} paused',
      if (s.gap > 0) '${Fmt.clock(s.gap * 1000)} not recorded',
    ];
    return Column(
      key: const ValueKey('time-in-zone'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.x12,
          children: [
            Text(
              'WHAT COUNTED',
              style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
            ),
            Text('$elapsed elapsed', style: small),
          ],
        ),
        if (hasHr) ...[
          const SizedBox(height: Space.x12),
          _Headline(
            time: Fmt.clock(parts[most] * 1000),
            zone: 'in Z$most',
            percent: pct(most),
          ),
          const SizedBox(height: Space.x4),
          _maxHr(t),
          const SizedBox(height: Space.x12),
        ] else
          _empty(t),
        if (hasHr || off.isNotEmpty)
          SizedBox(
            height: 16,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: fill,
              child: Row(
                key: const ValueKey('time-in-zone-bar'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var z = 1; z <= 5; z++)
                    if (parts[z] > 0)
                      _segment(
                        'time-in-zone-segment-$z',
                        parts[z],
                        color: HrZones.distribution(z, brightness),
                      ),
                  if (parts[0] > 0)
                    _segment(
                      'time-in-zone-segment-none',
                      parts[0],
                      color: t.inkMuted,
                    ),
                  if (s.paused + s.gap > 0)
                    _segment(
                      'time-in-zone-segment-off',
                      s.paused + s.gap,
                      hatch: t.inkMuted,
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: Space.x8),
        for (var z = 1; z <= 5; z++)
          if (parts[z] > 0)
            _PartRow(
              key: ValueKey('time-in-zone-row-$z'),
              swatch: HrZones.distribution(z, brightness),
              name: 'Z$z ${HrZones.name(z)}',
              detail: range(zones, z),
              time: Fmt.clock(parts[z] * 1000),
              tail: pct(z),
            ),
        if (noReading)
          _PartRow(
            key: const ValueKey('time-in-zone-row-none'),
            swatch: t.inkMuted,
            name: 'No heart rate',
            detail: 'moving, in no zone',
            time: Fmt.clock(parts[0] * 1000),
            tail: pct(0),
          ),
        if (s.paused > 0)
          _PartRow(
            key: const ValueKey('time-in-zone-row-paused'),
            hatch: t.inkMuted,
            name: 'Paused',
            detail:
                '$stops stop${stops == 1 ? '' : 's'}, not in the pace or '
                'the zones',
            time: Fmt.clock(s.paused * 1000),
            tail: 'Left out',
          ),
        if (s.gap > 0)
          _PartRow(
            key: const ValueKey('time-in-zone-row-gap'),
            hatch: t.inkMuted,
            name: 'Not recorded',
            detail: 'the app was not recording',
            time: Fmt.clock(s.gap * 1000),
            tail: 'Left out',
          ),
        const SizedBox(height: Space.x12),
        Wrap(
          key: const ValueKey('time-in-zone-sum'),
          alignment: WrapAlignment.spaceBetween,
          spacing: Space.x12,
          children: [
            Text(
              off.isEmpty
                  ? '${Fmt.clock(s.moving * 1000)} moving, no stops'
                  : [
                      '${Fmt.clock(s.moving * 1000)} moving',
                      ...off,
                    ].join(' + '),
              style: small,
            ),
            Text(
              '= $elapsed elapsed',
              style: RunSoloType.label13.copyWith(
                color: t.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _segment(String key, int seconds, {Color? color, Color? hatch}) =>
      Expanded(
        flex: seconds,
        child: Padding(
          key: ValueKey(key),
          padding: const EdgeInsets.only(right: 2),
          child: Swatch(color: color, hatch: hatch),
        ),
      );

  Widget _maxHr(RunSoloTokens t) {
    if (onMaxHrTap == null) {
      return Text(
        maxHrLine,
        key: const ValueKey('time-in-zone-max-hr'),
        style: RunSoloType.label13.copyWith(color: t.inkSecondary),
      );
    }
    return InkWell(
      key: const ValueKey('time-in-zone-max-hr'),
      onTap: onMaxHrTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Text(
                maxHrLine,
                style: RunSoloType.label13.copyWith(
                  color: t.inkPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            LaneIcon(LaneIcons.chevronRight, color: t.inkSecondary),
          ],
        ),
      ),
    );
  }

  Widget _empty(RunSoloTokens t) => InkWell(
    key: const ValueKey('time-in-zone-empty'),
    onTap: onPairStrap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.x8),
              child: Text(
                'No heart rate for this run. Pair a strap in Settings '
                'to see zones.',
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
            ),
          ),
          if (onPairStrap != null)
            LaneIcon(LaneIcons.chevronRight, color: t.inkSecondary),
        ],
      ),
    ),
  );
}

/// "27:00 in Z2" and "82% of moving": the zone the run was mostly in. Only
/// the numbers use the numeral face.
class _Headline extends StatelessWidget {
  const _Headline({
    required this.time,
    required this.zone,
    required this.percent,
  });
  final String time;
  final String zone;
  final String percent;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    Widget pair(String number, String word, double size) => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: number,
            style: RunSoloType.display44.copyWith(
              color: t.inkPrimary,
              fontSize: size,
            ),
          ),
          TextSpan(
            text: ' $word',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
        ],
      ),
    );
    return Wrap(
      key: const ValueKey('time-in-zone-headline'),
      alignment: WrapAlignment.spaceBetween,
      spacing: Space.x16,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [pair(time, zone, 44), pair(percent, 'of moving', 28)],
    );
  }
}

class _PartRow extends StatelessWidget {
  const _PartRow({
    super.key,
    this.swatch,
    this.hatch,
    required this.name,
    required this.detail,
    required this.time,
    required this.tail,
  });
  final Color? swatch;
  final Color? hatch;
  final String name;
  final String detail;
  final String time;
  final String tail;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final scaler = MediaQuery.textScalerOf(context);
    final figure = RunSoloType.body15.copyWith(
      color: t.inkPrimary,
      fontWeight: FontWeight.w700,
      fontFeatures: RunSoloType.tabular,
    );
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: Space.x8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: t.lineHair)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: Swatch(color: swatch, hatch: hatch),
            ),
            const SizedBox(width: Space.x12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                  ),
                  Text(
                    detail,
                    style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.x8),
            Text(time, style: figure),
            const SizedBox(width: Space.x8),
            SizedBox(
              width: scaler.scale(56),
              child: Text(
                tail,
                textAlign: TextAlign.right,
                style: RunSoloType.label13.copyWith(color: t.inkSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A flat [color], or [hatch] lines on nothing for time that was left out.
class Swatch extends StatelessWidget {
  const Swatch({super.key, this.color, this.hatch});
  final Color? color;
  final Color? hatch;

  @override
  Widget build(BuildContext context) {
    final h = hatch;
    if (h == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: CustomPaint(
        painter: _HatchPainter(h),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _HatchPainter extends CustomPainter {
  const _HatchPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    for (var x = -size.height; x < size.width; x += 5) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), line);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(3)),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_HatchPainter old) => old.color != color;
}
