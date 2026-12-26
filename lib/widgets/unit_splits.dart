import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/format.dart';
import '../platform/gateway.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';
import '../theme/zones.dart';
import 'chrome.dart' show RunButton, RunSheetHeader;
import 'time_in_zone.dart' show Swatch;

/// One split and what only its details say.
@immutable
class SplitLine {
  const SplitLine(this.split, {this.climb, this.truePace, this.coolDay});
  final engine.UnitSplit split;

  /// "+12 m"; null without elevation.
  final String? climb;

  /// Moving pace with hills and heat taken out, s/km; null when neither
  /// moved it.
  final double? truePace;

  /// Moving pace with the heat alone taken out, s/km; null when it was cool.
  final double? coolDay;
}

/// Run detail's splits: a row per km or mile with its pace, heart rate and
/// any stop inside it, and "Moving only | Elapsed" over them when the run has
/// time that was not moving. A longer bar is a slower split. Tap a row for
/// the rest: its times, each stop, the climb and the adjusted paces.
class UnitSplits extends StatefulWidget {
  const UnitSplits({
    super.key,
    required this.clock,
    required this.lines,
    required this.splitUnits,
    required this.units,
    required this.movingAvg,
    required this.elapsedAvg,
    required this.noHrColor,
  });
  final engine.RunClock clock;
  final List<SplitLine> lines;

  /// What one split covers; [units] is only the display.
  final Units splitUnits;
  final Units units;
  final double? movingAvg;
  final double? elapsedAvg;

  /// The bars of a run with no heart rate.
  final Color Function(RunSoloTokens t) noHrColor;

  @override
  State<UnitSplits> createState() => _UnitSplitsState();
}

class _UnitSplitsState extends State<UnitSplits> {
  bool _elapsed = false;
  bool _all = false;

  /// A marathon is not 42 rows until asked for.
  static const int _most = 12;
  static const int _first = 10;

  bool get _mile => widget.splitUnits == Units.mi;

  /// The split's own seconds, adding up. Its pace is the same figure when it
  /// is one whole unit of the display.
  ({int moving, int paused, int gap, int elapsed}) _seconds(
    engine.UnitSplit s,
  ) {
    final total = (s.elapsedMs / 1000).round();
    final p = engine.RunClock.wholeSeconds([
      s.movingMs.toDouble(),
      s.pausedMs.toDouble(),
      s.gapMs.toDouble(),
    ], total);
    return (moving: p[0], paused: p[1], gap: p[2], elapsed: total);
  }

  /// A split of one display unit: its time is its pace.
  bool _timeIsPace(engine.UnitSplit s) =>
      s.full && s.offM == 0 && widget.splitUnits == widget.units;

  String _pace(engine.UnitSplit s, {required bool elapsed}) {
    final sec = elapsed ? s.elapsedPaceSecPerKm : s.movingPaceSecPerKm;
    if (sec == null) return '--';
    if (!_timeIsPace(s)) return Fmt.pace(sec, widget.units);
    final t = _seconds(s);
    return Fmt.clock((elapsed ? t.elapsed : t.moving) * 1000);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final off = widget.clock.seconds.paused + widget.clock.seconds.gap > 0;
    final elapsed = _elapsed && off;
    final stops = widget.clock.stops.length;
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final lines = widget.lines;
    return Column(
      key: const ValueKey('unit-splits'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.x12,
          children: [
            Text(
              _mile ? 'PER-MILE SPLITS' : 'PER-KM SPLITS',
              style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
            ),
            if (off && stops > 0)
              Text(
                '$stops stop${stops == 1 ? '' : 's'} '
                '${elapsed ? 'counted' : 'left out'}',
                style: small,
              ),
          ],
        ),
        const SizedBox(height: Space.x12),
        if (off)
          Row(
            key: const ValueKey('splits-switch'),
            children: [
              for (final (mode, text, avg) in [
                (false, 'Moving only', widget.movingAvg),
                (true, 'Elapsed', widget.elapsedAvg),
              ]) ...[
                if (mode) const SizedBox(width: Space.x8),
                Expanded(
                  child: _SwitchHalf(
                    key: ValueKey('splits-${mode ? 'elapsed' : 'moving'}'),
                    text: text,
                    average: '${Fmt.paceUnit(avg, widget.units)} avg',
                    selected: mode == elapsed,
                    onTap: () => setState(() => _elapsed = mode),
                  ),
                ),
              ],
            ],
          )
        else
          Text(
            '${Fmt.paceUnit(widget.movingAvg, widget.units)} avg',
            key: const ValueKey('splits-average'),
            style: small,
          ),
        const SizedBox(height: Space.x4),
        if (!lines.any((l) => l.split.full)) ...[
          const SizedBox(height: Space.x8),
          Text(
            'Splits appear after the first full ${_mile ? 'mi' : 'km'}.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
        ] else
          ..._rows(context, t, elapsed),
      ],
    );
  }

  List<Widget> _rows(BuildContext context, RunSoloTokens t, bool elapsed) {
    final lines = widget.lines;
    var slowest = 0.0, longest = 0.0;
    for (final l in lines) {
      slowest = math.max(slowest, l.split.movingPaceSecPerKm ?? 0);
      longest = math.max(longest, l.split.elapsedPaceSecPerKm ?? 0);
    }
    // Room for the stops, but a long one does not squash every other bar.
    final full = math.max(slowest, math.min(longest, slowest * 1.3));
    final hr = lines.any((l) => l.split.avgHr != null);
    final some = !_all && lines.length > _most;
    return [
      for (final (i, l) in lines.take(some ? _first : lines.length).indexed)
        _row(context, t, l, full, elapsed: elapsed, hr: hr, first: i == 0),
      if (some)
        RunButton.tertiary(
          key: const ValueKey('splits-show-all'),
          label: 'Show all ${lines.length} splits',
          onPressed: () => setState(() => _all = true),
        ),
    ];
  }

  String _stopWords(engine.UnitSplit s, bool elapsed) {
    final n = s.stops.length;
    final time = Fmt.clock(_seconds(s).paused * 1000);
    return [
      n == 1 ? '$time stop' : '$n stops, $time',
      elapsed ? 'counted' : 'left out',
    ].join(' ');
  }

  Widget _row(
    BuildContext context,
    RunSoloTokens t,
    SplitLine l,
    double full, {
    required bool elapsed,
    required bool hr,
    required bool first,
  }) {
    final s = l.split;
    final scaler = MediaQuery.textScalerOf(context);
    final brightness = Theme.of(context).brightness;
    final color = s.zone == null
        ? widget.noHrColor(t)
        : HrZones.distribution(s.zone!, brightness);
    final moving = s.movingPaceSecPerKm;
    final bar = moving == null || full <= 0 ? null : moving / full;
    final stub = bar == null
        ? 0.0
        : math.min(
            1 - bar,
            math.max(0.0, s.elapsedPaceSecPerKm! - moving!) / full,
          );
    final note = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final warn = note.copyWith(color: t.semWarn, fontWeight: FontWeight.w600);
    final secs = _seconds(s);
    final notes = [
      if (!s.full) (Fmt.distance(s.distanceM, widget.units), note),
      if (secs.paused > 0) (_stopWords(s, elapsed), warn),
      if (s.edgeLost)
        ('Not recorded', warn)
      else if (secs.gap > 0)
        ('${Fmt.clock(secs.gap * 1000)} not recorded', warn),
      if (l.climb != null) ('${l.climb} climb', note),
    ];
    final paceSec = elapsed ? s.elapsedPaceSecPerKm : moving;
    final name = _name(s);
    final zone = s.zone;
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: [
        name.replaceFirst('Km', 'Kilometre'),
        if (paceSec != null) paceWords(paceSec, widget.units),
        if (s.avgHr != null) '${s.avgHr!.round()} beats per minute',
        if (zone != null) 'zone $zone',
        for (final n in notes) n.$1,
        'details',
      ].join(', '),
      onTap: () => _details(context, l),
      child: InkWell(
        key: ValueKey('split-${s.index + 1}'),
        onTap: () => _details(context, l),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: Space.x8),
          decoration: first
              ? null
              : BoxDecoration(
                  border: Border(top: BorderSide(color: t.lineHair)),
                ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: scaler.scale(_mile ? 48 : 42),
                    child: Text(name, softWrap: false, style: note),
                  ),
                  SizedBox(
                    width: scaler.scale(46),
                    child: Text(
                      _pace(s, elapsed: elapsed),
                      softWrap: false,
                      style: RunSoloType.body15.copyWith(
                        color: t.inkPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: RunSoloType.tabular,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SizedBox(
                      height: 8,
                      child: bar == null
                          ? null
                          : _Bar(fill: bar, stub: stub, color: color),
                    ),
                  ),
                  if (hr)
                    SizedBox(
                      width: scaler.scale(58) + 22,
                      child: s.avgHr == null
                          ? null
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                SizedBox(
                                  width: 8,
                                  height: 8,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${s.avgHr!.round()} bpm',
                                  softWrap: false,
                                  style: note,
                                ),
                              ],
                            ),
                    ),
                  const SizedBox(width: Space.x4),
                  LaneIcon(
                    LaneIcons.chevronRight,
                    size: 16,
                    color: t.inkSecondary,
                  ),
                ],
              ),
              if (notes.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(
                    left: scaler.scale(_mile ? 48 : 42),
                    top: 2,
                  ),
                  child: Wrap(
                    spacing: Space.x12,
                    children: [
                      for (final (text, style) in notes)
                        Text(text, style: style),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _name(engine.UnitSplit s) =>
      s.full ? '${_mile ? 'Mile' : 'Km'} ${s.index + 1}' : 'Last';

  void _details(BuildContext context, SplitLine l) {
    final s = l.split;
    final secs = _seconds(s);
    String clock(int seconds) => Fmt.clock(seconds * 1000);
    final units = widget.units;
    final rows = <(String, String)>[
      (s.edgeLost ? 'Moving, recorded part' : 'Moving', clock(secs.moving)),
      if (secs.paused > 0)
        for (final (i, p) in s.stops.indexed)
          (
            '${p.auto ? 'Auto-pause' : 'Pause'} at ${Fmt.clock(p.t0Ms)}',
            // One stop is the split's whole paused time, to the second.
            i == 0 && s.stops.length == 1
                ? clock(secs.paused)
                : clock((p.ms / 1000).round()),
          ),
      // Recording was off where it began or ended: when that was, nobody knows.
      if (s.edgeLost) ...[
        ('Elapsed', 'Not recorded'),
        ('Pace', 'Not recorded'),
      ] else ...[
        if (secs.gap > 0) ('Not recorded', clock(secs.gap)),
        ('Elapsed', clock(secs.elapsed)),
      ],
      if (!_timeIsPace(s) && s.movingPaceSecPerKm != null) ...[
        ('Moving pace', Fmt.paceUnit(s.movingPaceSecPerKm, units)),
        ('Elapsed pace', Fmt.paceUnit(s.elapsedPaceSecPerKm, units)),
      ],
      if (s.avgHr != null)
        ('Average heart rate', '${s.avgHr!.round()} bpm, mostly Z${s.zone}'),
      if (l.climb != null) ('Climb', l.climb!),
      if (l.truePace != null)
        (
          'True pace, hills and heat taken out',
          Fmt.paceUnit(l.truePace, units),
        ),
      if (l.coolDay != null)
        ('Cool-day estimate', Fmt.paceUnit(l.coolDay, units)),
    ];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final t = Theme.of(context).extension<RunSoloTokens>()!;
        return SafeArea(
          child: SingleChildScrollView(
            key: const ValueKey('split-details'),
            padding: const EdgeInsets.fromLTRB(
              Space.screenGutter,
              Space.x16,
              Space.screenGutter,
              Space.x24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RunSheetHeader(
                  title: s.full
                      ? _name(s)
                      : 'Last ${Fmt.distance(s.distanceM, units)}',
                ),
                for (final (label, value) in rows)
                  MergeSemantics(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: Space.x12),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: t.lineHair)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: RunSoloType.body15.copyWith(
                                color: t.inkSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: Space.x12),
                          Text(
                            value,
                            style: RunSoloType.body15.copyWith(
                              color: t.inkPrimary,
                              fontWeight: FontWeight.w700,
                              fontFeatures: RunSoloType.tabular,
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
      },
    );
  }
}

/// "6 minutes 3 seconds per kilometre", for a screen reader.
String paceWords(double secPerKm, Units units) {
  final parts = Fmt.pace(secPerKm, units).split(':');
  final m = int.tryParse(parts.first) ?? 0;
  final sec = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
  final time = [
    '$m minute${m == 1 ? '' : 's'}',
    if (sec > 0) '$sec second${sec == 1 ? '' : 's'}',
  ].join(' ');
  return '$time per ${units == Units.mi ? 'mile' : 'kilometre'}';
}

class _SwitchHalf extends StatelessWidget {
  const _SwitchHalf({
    super.key,
    required this.text,
    required this.average,
    required this.selected,
    required this.onTap,
  });
  final String text;
  final String average;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final ink = selected ? t.bgBase : t.inkPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: SupremeTheme.pill(context, Radii.chip),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.all(Space.x8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? t.inkPrimary : t.bgSunken,
            borderRadius: SupremeTheme.pill(context, Radii.chip),
            border: onLedger(t) ? null : Border.all(color: t.lineHair),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                textAlign: TextAlign.center,
                style: RunSoloType.label13.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                average,
                textAlign: TextAlign.center,
                style: RunSoloType.label13.copyWith(color: ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The split's pace as a length, with the time it stood still hatched on.
class _Bar extends StatelessWidget {
  const _Bar({required this.fill, required this.stub, required this.color});
  final double fill;
  final double stub;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: box.maxWidth * fill,
            child: Swatch(color: color),
          ),
          if (stub * box.maxWidth >= 1)
            SizedBox(
              width: box.maxWidth * stub,
              child: Padding(
                padding: EdgeInsets.only(
                  left: math.min(2, box.maxWidth * stub / 2),
                ),
                child: Swatch(hatch: t.inkSecondary),
              ),
            ),
        ],
      ),
    );
  }
}
