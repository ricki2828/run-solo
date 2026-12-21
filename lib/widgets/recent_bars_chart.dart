import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/format.dart';
import '../platform/gateway.dart' show RecordMode;
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';

/// The run-type colour a chart's bars take: free ice, intervals magenta,
/// the 12-minute test lime, and so on. The PB bar is cyan with a cyan tag.
extension RunTypeBarColour on RunSoloTokens {
  /// The PB bar: cyan, the colour that means "best" everywhere. A run type
  /// that is itself cyan (laps) is dimmed on the other bars so the PB stands.
  Color get pbBarColour => accentArc;

  Color barColourFor(RecordMode m) => switch (m) {
    RecordMode.free || RecordMode.treadmill => typeFree,
    RecordMode.trail => typeTrail,
    RecordMode.laps => typeLaps,
    RecordMode.intervals => typeIntervals,
    RecordMode.cooper => typeTests,
  };
}

/// One attempt on a [RecentBarsChart]: when, the value, and an optional
/// second reading (the heat-adjusted twin) drawn as a tick over the bar.
/// [noWeather] rings the bar instead when the twin does not exist.
class BarPoint {
  const BarPoint({
    required this.date,
    required this.value,
    this.twin,
    this.noWeather = false,
    this.accent = false,
  });
  final DateTime date;
  final double value;
  final double? twin;
  final bool noWeather;

  /// Drawn in the chart's [RecentBarsChart.accentColor] (an event run).
  final bool accent;
}

/// The GPS noise band drawn faintly behind the bars: [center] +/- [half],
/// in the chart's own units. A bar inside it is level with the centre.
class NoiseBand {
  const NoiseBand({
    required this.center,
    required this.half,
    required this.label,
    required this.detail,
    required this.caption,
  });
  final double center;
  final double half;

  /// Gutter label ("Noise") and its second line ("+/- 8 s").
  final String label;
  final String detail;

  /// The one-line legend under the chart.
  final String caption;
}

/// The one chart style for Trends and boards: recent attempts as vertical
/// bars, oldest left, newest right, starting at the left edge. The best bar
/// is Arc with a "PB" tag, the rest take [barColor] (the run-type colour); a dashed "Best" line, faint
/// grid, single-line dates (thinned so they never overlap) and a stated
/// direction ("Faster is taller"), then the values as a list.
///
/// Fewer than two points draws [ChartEmptyState] instead, never a chart.
/// Boards add the heat twin ticks, tap-to-select callout and the PB-moment
/// animation through the optional parameters.
class RecentBarsChart extends StatelessWidget {
  const RecentBarsChart({
    super.key,
    required this.points,
    required this.lowerIsBetter,
    required this.format,
    required this.direction,
    required this.emptyTitle,
    this.emptyBody,
    this.emptyArt,
    this.best,
    this.bestIndex,
    this.maxBars = 8,
    this.showValues = true,
    this.tick,
    this.axisSuffix = '',
    this.roundTo = 1,
    this.steps,
    this.showTwins = false,
    this.selected,
    this.onSelect,
    this.selectedLabel,
    this.moment,
    this.previousBest,
    this.noise,
    this.caption,
    this.chartKey,
    this.barColor,
    this.accentColor,
    this.minSpan = 0,
  });

  /// Chronological, oldest first; at most [maxBars] are drawn (the newest).
  final List<BarPoint> points;

  /// Times and paces: true. Distance and scores: false.
  final bool lowerIsBetter;
  final String Function(double) format;

  /// "Faster is taller".
  final String direction;
  final String emptyTitle;
  final String? emptyBody;

  /// A bundled picture for the empty state, in place of the ghost bars.
  final String? emptyArt;

  /// The best value across every attempt, older ones included; defaults to
  /// the best shown.
  final double? best;

  /// Index (into the drawn bars) of the PB bar; -1 when the PB is older
  /// than the shown attempts. Defaults to the bar equal to the best.
  final int? bestIndex;
  final int maxBars;

  /// The readable list under the chart; off where the screen already has one.
  final bool showValues;

  /// Short axis text ("24:30"); defaults to [format].
  final String Function(double)? tick;

  /// Appended to the axis-start note ("/km").
  final String axisSuffix;

  /// The axis baseline rounds outward to a multiple of this.
  final double roundTo;

  /// Round grid steps (largest last). Given: labelled gridlines in the
  /// right gutter; null: three plain lines.
  final List<double>? steps;
  final bool showTwins;
  final int? selected;
  final ValueChanged<int?>? onSelect;
  final String Function(int)? selectedLabel;

  /// The PB moment (A11.4): the new bar grows, then the Best line moves
  /// from [previousBest]. Null outside the moment.
  final Animation<double>? moment;
  final double? previousBest;
  final NoiseBand? noise;

  /// A plain-words line under the axis note (what the bars compare).
  final String? caption;

  /// Key of the chart's tap area.
  final Key? chartKey;

  /// The non-PB bars' colour (the run type's); null keeps them neutral.
  final Color? barColor;

  /// The colour of the bars whose [BarPoint.accent] is set.
  final Color? accentColor;

  /// The smallest range the axis may cover, in the chart's units, so a few
  /// seconds of noise never looks like a big gap (30 for s/km charts).
  final double minSpan;

  static const double kHeight = 224;
  static const double _gutter = 56;

  @override
  Widget build(BuildContext context) {
    // Boards own their selection; every other chart keeps its own, so a bar
    // is always tappable for its date and value.
    if (onSelect != null) return _build(context, selected, onSelect!);
    return _LocalSelection(
      builder: (context, sel, set) => _build(context, sel, set),
    );
  }

  Widget _build(
    BuildContext context,
    int? selected,
    ValueChanged<int?> onSelect,
  ) {
    if (points.length < 2) {
      return ChartEmptyState(title: emptyTitle, body: emptyBody, art: emptyArt);
    }
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final shown = points.length > maxBars
        ? points.sublist(points.length - maxBars)
        : points;
    final values = [for (final p in shown) p.value];
    final shownBest = lowerIsBetter
        ? values.reduce(math.min)
        : values.reduce(math.max);
    final bestValue = best ?? shownBest;
    // Only a unique best is a PB: two bars level on the best, at the value
    // as it is shown, share the honour, so neither gets the tag or the ink
    // bar.
    final shownFmt = format;
    final bestText = shownFmt(bestValue);
    final atBest = shown.where((p) => shownFmt(p.value) == bestText).length;
    final pb =
        bestIndex ??
        (atBest == 1 ? shown.indexWhere((p) => p.value == bestValue) : -1);
    final scale = _BarScale(
      values: [
        ...values,
        bestValue,
        ?previousBest,
        if (showTwins)
          for (final p in shown) ?p.twin,
      ],
      lowerIsBetter: lowerIsBetter,
      roundTo: roundTo,
      minSpan: minSpan,
    );
    final tickFmt = tick ?? format;
    Widget painter(double growT, double moveT) => CustomPaint(
      painter: _BarsPainter(
        points: shown,
        scale: scale,
        bestValue: bestValue,
        pb: pb,
        format: format,
        tick: tickFmt,
        steps: steps,
        lowerIsBetter: lowerIsBetter,
        maxBars: maxBars,
        showTwins: showTwins,
        selected: selected,
        selectedLabel:
            selectedLabel ??
            (i) => '${Fmt.dayDate(shown[i].date)} · ${format(shown[i].value)}',
        growT: growT,
        moveT: moveT,
        previousBest: previousBest,
        noise: noise,
        barColor: barColor,
        accentColor: accentColor,
        tokens: t,
      ),
    );
    final m = moment;
    final chart = m == null
        ? painter(1, 1)
        : AnimatedBuilder(
            animation: m,
            builder: (context, _) => painter(
              const Interval(
                0,
                0.625,
                curve: MotionCurves.emphasized,
              ).transform(m.value),
              const Interval(
                0.625,
                1,
                curve: MotionCurves.standard,
              ).transform(m.value),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${direction.toUpperCase()} · LAST ${shown.length}',
          style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
        ),
        const SizedBox(height: Space.x8),
        Semantics(
          label:
              '$direction. Best ${format(bestValue)}. '
              '${shown.length} recent attempts.',
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                final slot = (box.maxWidth - _gutter) / maxBars;
                final dx = d.localPosition.dx;
                final i = dx < 0 || dx >= slot * shown.length
                    ? null
                    : (dx / slot).floor();
                onSelect(i == selected ? null : i);
              },
              child: SizedBox(
                key: chartKey,
                height: kHeight,
                width: double.infinity,
                child: chart,
              ),
            ),
          ),
        ),
        const SizedBox(height: Space.x8),
        // One short line, always with the axis note: the caption (ellipsized)
        // then "axis from X"; plain "Axis starts at X" when there is no caption.
        Builder(
          builder: (_) {
            final note = noise?.caption ?? caption;
            final style = RunSoloType.micro11.copyWith(color: t.inkSecondary);
            final axis = tickFmt(scale.base) + axisSuffix;
            if (note == null) return Text('Axis starts at $axis', style: style);
            return Row(
              children: [
                Flexible(
                  child: Text(
                    note,
                    key: noise == null
                        ? const ValueKey('distance-trend-caption')
                        : null,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                Text(
                  ' · axis from $axis',
                  maxLines: 1,
                  softWrap: false,
                  style: style,
                ),
              ],
            );
          },
        ),
        if (showValues) ...[
          const SizedBox(height: Space.x16),
          for (var i = shown.length - 1; i >= 0; i--)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.x8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      Fmt.dayDate(shown[i].date),
                      style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                    ),
                  ),
                  if (i == pb)
                    Padding(
                      padding: const EdgeInsets.only(right: Space.x12),
                      child: Text(
                        'PB',
                        style: RunSoloType.label13.copyWith(color: t.accentArc),
                      ),
                    ),
                  Text(
                    format(shown[i].value),
                    style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _LocalSelection extends StatefulWidget {
  const _LocalSelection({required this.builder});
  final Widget Function(BuildContext, int?, ValueChanged<int?>) builder;

  @override
  State<_LocalSelection> createState() => _LocalSelectionState();
}

class _LocalSelectionState extends State<_LocalSelection> {
  int? _sel;

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _sel, (i) => setState(() => _sel = i));
}

/// The bundled spot art an empty chart may show (no new assets).
abstract final class ChartArt {
  static const mascot = 'assets/art/run_mascot_ready.webp';
  static const trophy = 'assets/art/shared_trophy_streak.webp';
}

/// Shared by 0 and 1 attempt on every chart: a line of plain words over
/// [art] (a bundled picture) when one is given, else three faint outline
/// bars. Never a chart with fewer than two points.
class ChartEmptyState extends StatelessWidget {
  const ChartEmptyState({super.key, required this.title, this.body, this.art});
  final String title;
  final String? body;

  /// A bundled picture ([ChartArt]) drawn in place of the ghost bars.
  final String? art;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.cardPadding),
      decoration: BoxDecoration(
        color: t.bgRaised,
        borderRadius: BorderRadius.circular(
          onLedger(t) ? Ledger.radiusCard : Radii.card,
        ),
        border: onLedger(t) ? null : Border.all(color: t.lineHair),
      ),
      child: Row(
        children: [
          if (art != null)
            Image.asset(art!, width: 64, height: 64, excludeFromSemantics: true)
          else
            SizedBox(
              width: 56,
              height: 48,
              child: CustomPaint(painter: _GhostBarsPainter(t.inkMuted)),
            ),
          const SizedBox(width: Space.x16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                ),
                if (body != null) ...[
                  const SizedBox(height: Space.x4),
                  Text(
                    body!,
                    style: RunSoloType.body15.copyWith(color: t.inkSecondary),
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

class _GhostBarsPainter extends CustomPainter {
  _GhostBarsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    const heights = [0.4, 0.65, 1.0];
    for (var i = 0; i < 3; i++) {
      final h = size.height * heights[i];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * 20.0 + 1, size.height - h, 14, h),
          const Radius.circular(3),
        ),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_GhostBarsPainter old) => old.color != color;
}

/// Goodness scale: better is up. The baseline sits 15% of the range past
/// the worst so the worst bar still shows, rounded outward to [roundTo];
/// the best stops 6% short of the top.
class _BarScale {
  _BarScale({
    required List<double> values,
    required this.lowerIsBetter,
    required double roundTo,
    double minSpan = 0,
  }) {
    final hi = values.reduce(math.max);
    final lo = values.reduce(math.min);
    var span = math.max(hi - lo, minSpan);
    if (span == 0) span = hi.abs() * 0.02;
    if (span == 0) span = 1;
    if (lowerIsBetter) {
      top = lo - span * 0.06;
      base = ((hi + span * 0.15) / roundTo).ceil() * roundTo;
    } else {
      top = hi + span * 0.06;
      base = ((lo - span * 0.15) / roundTo).floor() * roundTo;
    }
  }
  final bool lowerIsBetter;
  late final double top;
  late final double base;

  /// 0 at the baseline, 1 at the top.
  double frac(double v) =>
      ((lowerIsBetter ? base - v : v - base) /
              (lowerIsBetter ? base - top : top - base))
          .clamp(0.0, 1.0);
}

/// Minimum clear space between two date labels, dp.
const double kLabelGap = 8;

/// Which date labels to draw: the indices kept, never closer than
/// [kLabelGap] to each other and never off the left edge. The PB, newest and
/// oldest go first, then the rest left to right; a label that would break
/// the gap is dropped.
@visibleForTesting
List<int> dateLabelSlots({
  required List<double> widths,
  required double slot,
  required int pb,
}) {
  final n = widths.length;
  final order = <int>[
    if (pb >= 0 && pb < n) pb,
    if (n - 1 != pb) n - 1,
    if (0 != pb && 0 != n - 1) 0,
    for (var i = 1; i < n - 1; i++)
      if (i != pb) i,
  ];
  final taken = <(double, double)>[];
  final kept = <int>[];
  for (final i in order) {
    final left = i * slot + slot / 2 - widths[i] / 2;
    final right = left + widths[i];
    if (left < 0) continue;
    if (taken.any((o) => left < o.$2 + kLabelGap && right > o.$1 - kLabelGap)) {
      continue;
    }
    taken.add((left, right));
    kept.add(i);
  }
  return kept..sort();
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.points,
    required this.scale,
    required this.bestValue,
    required this.pb,
    required this.format,
    required this.tick,
    required this.steps,
    required this.lowerIsBetter,
    required this.maxBars,
    required this.showTwins,
    required this.selected,
    required this.selectedLabel,
    required this.growT,
    required this.moveT,
    required this.previousBest,
    required this.noise,
    required this.barColor,
    required this.accentColor,
    required this.tokens,
  });
  final List<BarPoint> points;
  final _BarScale scale;
  final double bestValue;
  final int pb;
  final String Function(double) format;
  final String Function(double) tick;
  final List<double>? steps;
  final bool lowerIsBetter;
  final int maxBars;
  final bool showTwins;
  final int? selected;
  final String Function(int)? selectedLabel;
  final double growT;
  final double moveT;
  final double? previousBest;
  final NoiseBand? noise;
  final Color? barColor;
  final Color? accentColor;
  final RunSoloTokens tokens;

  static const _gutter = RecentBarsChart._gutter;
  static const _top = 40.0, _bottomOne = 24.0, _bottomTwo = 38.0;

  TextPainter _tp(
    String s,
    Color c, {
    FontWeight w = FontWeight.w500,
    double size = 11,
  }) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        fontFamily: RunSoloType.ui,
        fontSize: size,
        fontWeight: w,
        color: c,
        fontFeatures: RunSoloType.tabular,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  /// With a PB bar in view the other bars are muted so the PB pops; a run
  /// type that is itself cyan (laps) is muted harder. With no PB in view the
  /// bars keep their full run-type colour.
  Color get _otherBar => _muted(barColor ?? tokens.inkMuted);

  Color _muted(Color c) {
    final hasPb = pb >= 0 && pb < points.length;
    final p = tokens.pbBarColour;
    final d = math.sqrt(
      math.pow((c.r - p.r) * 255, 2) +
          math.pow((c.g - p.g) * 255, 2) +
          math.pow((c.b - p.b) * 255, 2),
    );
    if (d < 60) return c.withValues(alpha: 0.35);
    return hasPb ? c.withValues(alpha: 0.5) : c;
  }

  void _dashed(Canvas canvas, double y, double x1, Paint paint) {
    for (var x = 0.0; x < x1; x += 7) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + 3, x1), y), paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final plotW = size.width - _gutter;
    final slot = plotW / maxBars;
    // Every date shows: one line when they all fit, else day over month.
    final oneLine = [
      for (final p in points) _tp(Fmt.dayMonth(p.date), tokens.inkSecondary),
    ];
    final allFit =
        dateLabelSlots(
          widths: [for (final l in oneLine) l.width],
          slot: slot,
          pb: pb,
        ).length ==
        points.length;
    final bottom = size.height - (allFit ? _bottomOne : _bottomTwo);
    double y(double v) => bottom - (bottom - _top) * scale.frac(v);
    final n = points.length;
    final barW = math.min(24.0, slot * 0.6);
    final by = y(bestValue);

    // Faint grid: round-step lines with gutter labels, or three plain ones.
    final gridPaint = Paint()
      ..color = tokens.lineHair
      ..strokeWidth = 1;
    final st = steps;
    if (st == null) {
      for (var k = 1; k <= 3; k++) {
        final yy = bottom - (bottom - _top) * k / 3;
        canvas.drawLine(Offset(0, yy), Offset(plotW, yy), gridPaint);
      }
    } else {
      final lo = math.min(scale.base, scale.top);
      final hi = math.max(scale.base, scale.top);
      final step = st.firstWhere(
        (s) => (hi - lo) / s <= 3.2,
        orElse: () => st.last,
      );
      for (var v = (lo / step).ceil() * step; v <= hi; v += step) {
        final yy = y(v);
        if ((yy - by).abs() < 12 || yy > bottom - 4) continue;
        canvas.drawLine(Offset(0, yy), Offset(plotW, yy), gridPaint);
        final tp = _tp(tick(v), tokens.inkMuted);
        tp.paint(canvas, Offset(plotW + 6, yy - tp.height / 2));
      }
    }
    canvas.drawLine(
      Offset(0, bottom),
      Offset(plotW, bottom),
      Paint()
        ..color = tokens.inkMuted
        ..strokeWidth = 1,
    );

    // The noise band, faint, behind the bars, labelled in the gutter.
    final nb = noise;
    if (nb != null) {
      final y0 = y(nb.center - nb.half), y1 = y(nb.center + nb.half);
      canvas.drawRect(
        Rect.fromLTRB(0, math.min(y0, y1), plotW, math.max(y0, y1)),
        Paint()..color = tokens.inkPrimary.withValues(alpha: 0.08),
      );
      var ly = (y0 + y1) / 2;
      if ((ly - by).abs() < 30) ly = by + 30;
      final l1 = _tp(nb.label, tokens.inkSecondary);
      final l2 = _tp(nb.detail, tokens.inkSecondary);
      l1.paint(canvas, Offset(plotW + 6, ly - l1.height));
      l2.paint(canvas, Offset(plotW + 6, ly));
    }

    // Bars.
    Rect? lastValueRect;
    for (var i = 0; i < n; i++) {
      final x = i * slot + (slot - barW) / 2;
      final vy = y(points[i].value);
      final isPb = i == pb;
      final top = isPb ? bottom - (bottom - vy) * growT : vy;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTRB(x, top, x + barW, bottom),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        ),
        Paint()
          ..color = isPb
              ? tokens.pbBarColour
              : points[i].accent && accentColor != null
              ? _muted(accentColor!)
              : _otherBar,
      );
      if (showTwins) {
        final twin = points[i].twin;
        if (twin != null) {
          canvas.drawLine(
            Offset(x - 3, y(twin)),
            Offset(x + barW + 3, y(twin)),
            Paint()
              ..color = tokens.inkSecondary
              ..strokeWidth = 2,
          );
        } else if (points[i].noWeather) {
          canvas.drawCircle(
            Offset(x + barW / 2, vy - 9),
            2.5,
            Paint()
              ..color = tokens.inkMuted
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        }
      }
      if (selected == i) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTRB(x - 2, vy - 2, x + barW + 2, bottom),
            topLeft: const Radius.circular(3),
            topRight: const Radius.circular(3),
          ),
          Paint()
            ..color = tokens.inkPrimary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
      // A value on every bar (12 or fewer): "what was the number?" needs
      // no tap. It sits above the bar, or above its twin tick.
      var labelTop = vy;
      final twinY = showTwins && points[i].twin != null
          ? y(points[i].twin!)
          : null;
      if (twinY != null) labelTop = math.min(vy, twinY);
      // Past 12 bars, or when a wide value would touch its neighbour, every
      // second one (the PB and the picked bar always).
      final probe = _tp(tick(points[i].value), tokens.inkSecondary, size: 12);
      final tight = probe.width > slot - 2;
      final show = !tight || isPb || selected == i || (n - 1 - i) % 2 == 0;
      if (show && (!isPb || growT >= 1)) {
        final vl = _tp(
          tick(points[i].value),
          isPb ? tokens.inkPrimary : tokens.inkSecondary,
          w: isPb ? FontWeight.w700 : FontWeight.w500,
          size: 12,
        );
        final vx = (x + barW / 2 - vl.width / 2).clamp(0.0, plotW - vl.width);
        var vyTop = labelTop - vl.height - 3;
        // Neighbouring bars of near-equal height would print their values on
        // top of each other: lift this one clear of the last.
        final prev = lastValueRect;
        if (prev != null &&
            vx < prev.right + 6 &&
            vyTop < prev.bottom &&
            vyTop + vl.height > prev.top) {
          vyTop = prev.top - vl.height - 1;
        }
        vl.paint(canvas, Offset(vx, vyTop));
        lastValueRect = Rect.fromLTWH(vx, vyTop, vl.width, vl.height);
        labelTop = vyTop;
      }
      if (isPb && growT >= 1) {
        final pl = _tp('PB', tokens.accentArc, w: FontWeight.w800, size: 12);
        pl.paint(
          canvas,
          Offset(x + barW / 2 - pl.width / 2, labelTop - pl.height - 2),
        );
      }
    }

    if (allFit) {
      for (var i = 0; i < n; i++) {
        final tp = oneLine[i];
        tp.paint(
          canvas,
          Offset(i * slot + slot / 2 - tp.width / 2, bottom + 6),
        );
      }
    } else {
      for (var i = 0; i < n; i++) {
        final d = points[i].date;
        final day = _tp('${d.day}', tokens.inkSecondary);
        final mon = _tp(Fmt.dayMonth(d).split(' ').last, tokens.inkSecondary);
        final cx = i * slot + slot / 2;
        day.paint(canvas, Offset(cx - day.width / 2, bottom + 5));
        mon.paint(canvas, Offset(cx - mon.width / 2, bottom + 5 + day.height));
      }
    }

    // The Best line; in the PB moment it moves up from the old best,
    // which stays behind as a ghost ("was 51:10").
    var lineY = by;
    final prev = previousBest;
    if (prev != null) {
      final oldY = y(prev);
      lineY = oldY + (by - oldY) * moveT;
      if (moveT < 1) {
        _dashed(
          canvas,
          oldY,
          plotW,
          Paint()
            ..color = tokens.inkMuted.withValues(alpha: 0.45)
            ..strokeWidth = 1,
        );
        final tp = _tp('was ${tick(prev)}', tokens.inkMuted);
        tp.paint(canvas, Offset(plotW + 6, oldY - tp.height / 2));
      }
    }
    _dashed(
      canvas,
      lineY,
      plotW,
      Paint()
        ..color = tokens.inkSecondary
        ..strokeWidth = 1,
    );
    final bl = _tp('Best', tokens.inkPrimary);
    final bv = _tp(tick(bestValue), tokens.inkSecondary);
    bl.paint(canvas, Offset(plotW + 6, lineY - bl.height));
    bv.paint(canvas, Offset(plotW + 6, lineY + 1));

    // The tap callout: "Sat 20 Sep · 24:05 · 17 s off your best".
    final sel = selected;
    if (sel != null && sel < n && selectedLabel != null) {
      final label = selectedLabel!(sel);
      var tp = _tp(label, tokens.inkPrimary, size: 12);
      // A long label scales down to the canvas rather than bleeding off it.
      if (tp.width > size.width - 24) {
        tp = _tp(
          label,
          tokens.inkPrimary,
          size: math.max(8, 12 * (size.width - 24) / tp.width),
        );
      }
      final w = math.min(size.width, tp.width + 24);
      final cx = sel * slot + slot / 2;
      final bx = (cx - w / 2).clamp(0.0, size.width - w);
      final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, 0, w, 24),
        const Radius.circular(8),
      );
      canvas.drawRRect(box, Paint()..color = tokens.bgRaised);
      canvas.drawRRect(
        box,
        Paint()
          ..color = tokens.lineHair
          ..style = PaintingStyle.stroke,
      );
      tp.paint(canvas, Offset(bx + (w - tp.width) / 2, 12 - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.points != points ||
      old.bestValue != bestValue ||
      old.growT != growT ||
      old.moveT != moveT ||
      old.selected != selected ||
      old.noise != noise ||
      old.barColor != barColor ||
      old.accentColor != accentColor ||
      old.tokens != tokens;
}
