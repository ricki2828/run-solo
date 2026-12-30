import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// One mark on the lane rail: a 0-100 [value] (a percentile), its data
/// [color] and a short [label] ("SPEED 60").
@immutable
class LaneMark {
  const LaneMark({
    required this.value,
    required this.color,
    required this.label,
  });
  final double value;
  final Color color;
  final String label;

  @override
  bool operator ==(Object other) =>
      other is LaneMark &&
      other.value == value &&
      other.color == color &&
      other.label == label;

  @override
  int get hashCode => Object.hash(value, color, label);
}

/// Where a label [w] wide centred on [x] sits on a rail [width] wide: its
/// centre, pulled in so the label never leaves the rail.
double laneLabelCentre(double x, double w, double width) =>
    math.min(math.max(x, w / 2), math.max(w / 2, width - w / 2));

/// Which lane labels go above the rail (true) and which below, for marks at
/// [xs] with labels [widths] wide on a rail [width] wide: walking left to
/// right, a label that would crowd the last one above (less than [gap]
/// between) goes below. Null when one would touch on both sides: the labels
/// then go in a key under the rail instead.
List<bool>? laneLabelSides(
  List<double> xs,
  List<double> widths,
  double width, {
  double gap = 12,
}) {
  final order = [for (var i = 0; i < xs.length; i++) i]
    ..sort((a, b) => xs[a].compareTo(xs[b]));
  final above = List<bool>.filled(xs.length, true);
  (double, double)? lastAbove, lastBelow;
  bool clear((double, double)? last, double c, double w) =>
      last == null || c - last.$1 >= (last.$2 + w) / 2 + gap;
  for (final i in order) {
    final w = widths[i];
    final c = laneLabelCentre(xs[i], w, width);
    if (clear(lastAbove, c, w)) {
      lastAbove = (c, w);
    } else if (clear(lastBelow, c, w)) {
      above[i] = false;
      lastBelow = (c, w);
    } else {
      return null;
    }
  }
  return above;
}

/// Bar heights for the pack's [bars] in a plot [plot] tall: the tallest
/// fills it, a bar above zero is never under 3; one of zero or less, or
/// not a number, is empty.
List<double> packHeights(List<double> bars, double plot) {
  final top = bars.where((b) => b.isFinite).fold(0.0, math.max);
  return [
    for (final b in bars)
      top <= 0 || !b.isFinite || b <= 0 ? 0.0 : math.max(3.0, b / top * plot),
  ];
}

/// A 0-100 [value]'s dot centre on a lane rail [width] wide, dots [dot] in
/// radius kept inside it; a value that is not a number at the start.
double laneX(double value, double width, {double dot = 7}) =>
    dot +
    (value.isNaN ? 0.0 : value.clamp(0.0, 100.0) / 100) * (width - 2 * dot);

/// Dot centres for lane [values] on a rail [width] wide, moved apart just
/// enough that no two are closer than [gap] (their ringed dots would overlap:
/// 80 and 85 on a phone). Each dot moves as little as it can, the order never
/// changes, and all stay on the rail. The labels carry the exact figures.
List<double> laneDots(
  List<double> values,
  double width, {
  double dot = 7,
  double gap = 20,
}) {
  final n = values.length;
  final xs = [for (final v in values) laneX(v, width, dot: dot)];
  if (n < 2) return xs;
  final room = math.max(0.0, width - 2 * dot);
  final g = math.min(gap, room / (n - 1));
  final order = [for (var i = 0; i < n; i++) i]
    ..sort((a, b) {
      final c = xs[a].compareTo(xs[b]);
      return c != 0 ? c : a.compareTo(b);
    });
  // With the gaps taken out, "at least g apart" is "never going down":
  // average each run that does (pool adjacent violators).
  final blocks = <(double sum, int count)>[];
  for (var i = 0; i < n; i++) {
    var block = (xs[order[i]] - i * g, 1);
    while (blocks.isNotEmpty &&
        blocks.last.$1 / blocks.last.$2 > block.$1 / block.$2) {
      final last = blocks.removeLast();
      block = (last.$1 + block.$1, last.$2 + block.$2);
    }
    blocks.add(block);
  }
  final top = math.max(dot, width - dot - (n - 1) * g);
  final out = List<double>.of(xs);
  var i = 0;
  for (final (sum, count) in blocks) {
    final at = (sum / count).clamp(dot, top);
    for (var k = 0; k < count; k++, i++) {
      out[order[i]] = at + i * g;
    }
  }
  return out;
}

/// Where the lane dots are while they slide in, [t] from 0 to 1, for resting
/// centres [xs]: all start at [from]. In a [moment] they leave one after the
/// other, the furthest first, so no dot ever passes another.
List<double> laneSlide(
  List<double> xs,
  double t, {
  required double from,
  bool moment = false,
}) {
  final n = xs.length;
  final order = [for (var i = 0; i < n; i++) i]
    ..sort((a, b) {
      final c = xs[b].compareTo(xs[a]);
      return c != 0 ? c : b.compareTo(a);
    });
  final out = List<double>.of(xs);
  for (final (rank, i) in order.indexed) {
    final p = moment
        ? momentCurve.transform(seg(t, rank / n * 0.4, rank / n * 0.4 + 0.6))
        : outCubic(t);
    out[i] = lerpD(from, xs[i], p);
  }
  return out;
}

/// The muted pack silhouette (a bell over [n] bars) shown while the
/// runner's place is still being worked out. A shape, not data.
List<double> packSilhouette(int n) => [
  for (var i = 0; i < n; i++)
    math.exp(-math.pow((i - (n - 1) / 2) / (n / 5), 2) / 2),
];

/// 6. Pack and lane strip. [PackLaneStrip.pack]: the age-band pack as a
/// bell of bars with the runner's bar in ink. [PackLaneStrip.lanes]: lane
/// percentiles as dots on one 0-100 rail. Calm: rise or glide together
/// (220 ms). Moment: a wave, then the runner's bar steps up (800 ms).
/// Sparse: the muted silhouette (pack) or a bare rail (lanes), with
/// [caption] ("Calibrating").
class PackLaneStrip extends StatelessWidget {
  const PackLaneStrip.pack({
    super.key,
    required List<double> this.bars,
    required this.you,
    required Color this.barColor,
    this.youLabel = 'YOU',
    this.caption,
    this.height = 56,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  }) : marks = null,
       showLabels = true;

  const PackLaneStrip.lanes({
    super.key,
    required List<LaneMark> this.marks,
    this.caption,
    this.showLabels = true,
    this.height = 44,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  }) : bars = null,
       you = null,
       barColor = null,
       youLabel = 'YOU';

  final List<double>? bars;

  /// The runner's bar; null while calibrating. An index outside [bars] is
  /// treated as calibrating too (no YOU is drawn on a bar that is not
  /// there).
  final int? you;
  final Color? barColor;
  final String youLabel;
  final List<LaneMark>? marks;
  final String? caption;

  /// Lanes only: false draws the dots alone, no labels and no key (a short
  /// phone, where the sentence beside it names the lanes that matter).
  final bool showLabels;
  final double height;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 800);

  bool get _sparse {
    final b = bars;
    if (b != null) {
      final y = you;
      return b.isEmpty ||
          y == null ||
          y < 0 ||
          y >= b.length ||
          b.every((v) => !v.isFinite || v <= 0);
    }
    return marks!.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final note = caption;
    // A mark that is not a number has no place on the rail.
    final lanes = marks == null
        ? null
        : [
            for (final m in marks!)
              if (!m.value.isNaN) m,
          ];
    if (lanes != null) {
      return visualSemantics(
        semanticLabel,
        LayoutBuilder(
          builder: (context, box) => _lanes(l, scaler, lanes, box.maxWidth),
        ),
      );
    }
    final tall = height;
    return visualSemantics(
      semanticLabel,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          paintedWords(
            [if (!_sparse) youLabel],
            SizedBox(
              height: tall,
              width: double.infinity,
              child: VisualClock(
                beat: beat,
                moment: moment,
                play: play,
                t: t,
                builder: (context, t) => CustomPaint(
                  painter: _PackPainter(
                    bars: _sparse ? packSilhouette(16) : bars!,
                    you: _sparse ? null : you,
                    barColor: _sparse ? l.rail : barColor!,
                    youLabel: youLabel,
                    look: l,
                    scaler: scaler,
                    beat: beat,
                    t: t,
                  ),
                ),
              ),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note, style: l.label),
          ],
        ],
      ),
    );
  }

  /// The rail with each label over or under its dot; when they cannot all
  /// fit, dots only and a key under the rail.
  Widget _lanes(
    VisualLook l,
    TextScaler scaler,
    List<LaneMark> lanes,
    double width,
  ) {
    const dot = _LanePainter._dot;
    final painters = [
      for (final m in lanes) paintText(m.label, l.label, scaler),
    ];
    final widths = [for (final p in painters) p.width];
    final labelH = painters.isEmpty ? 0.0 : painters.first.height;
    for (final p in painters) {
      p.dispose();
    }
    final xs = laneDots([for (final m in lanes) m.value], width, dot: dot);
    final sides = lanes.isEmpty || !showLabels
        ? null
        : laneLabelSides(xs, widths, width);
    final rail = 2 * dot + 8;
    final tall = sides == null
        ? rail
        : math.max(height, 2 * (labelH + dot + 4));
    final note = caption;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        paintedWords(
          [if (sides != null) ...lanes.map((m) => m.label)],
          SizedBox(
            height: tall,
            width: double.infinity,
            child: VisualClock(
              beat: beat,
              moment: moment,
              play: play,
              t: t,
              builder: (context, t) => CustomPaint(
                painter: _LanePainter(
                  marks: lanes,
                  sides: sides,
                  look: l,
                  scaler: scaler,
                  beat: beat,
                  t: t,
                ),
              ),
            ),
          ),
        ),
        if (sides == null && lanes.isNotEmpty && showLabels) ...[
          const SizedBox(height: 4),
          Wrap(
            key: const ValueKey('lane-key'),
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final m in lanes)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Ringed like its dot on the rail: a lane colour alone
                    // is about 1.4:1 on the cobalt hero, the ring is 4.8:1.
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: m.color,
                        shape: BoxShape.circle,
                        border: Border.all(color: l.surface, width: 2),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(m.label, style: l.label),
                  ],
                ),
            ],
          ),
        ],
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note, style: l.label),
        ],
      ],
    );
  }
}

class _PackPainter extends CustomPainter {
  _PackPainter({
    required this.bars,
    required this.you,
    required this.barColor,
    required this.youLabel,
    required this.look,
    required this.scaler,
    required this.beat,
    required this.t,
  });

  final List<double> bars;
  final int? you;
  final Color barColor;
  final String youLabel;
  final VisualLook look;
  final TextScaler scaler;
  final VisualBeat beat;
  final double t;

  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final n = bars.length;
    if (n == 0) return;
    final tag = you == null
        ? null
        : paintText(youLabel, look.label.copyWith(color: look.surface), scaler);
    final head = tag == null ? 0.0 : tag.height + 6;
    final plot = size.height - head;
    final heights = packHeights(bars, plot);
    final w = (size.width - _gap * (n - 1)) / n;
    final r = Radius.circular(math.min(3, w / 3));
    (int, double, double)? youAt;
    for (var i = 0; i < n; i++) {
      final mine = i == you;
      final double p;
      if (beat == VisualBeat.calm) {
        p = outCubic(t);
      } else if (mine) {
        // The runner's bar steps up after the wave.
        p = outBack(seg(t, 0.6, 1), 1.4);
      } else {
        p = outCubic(seg(t, i / n * 0.4, i / n * 0.4 + 0.45));
      }
      final full = heights[i];
      // The runner's bar stands a little over its neighbours.
      final h = (mine ? math.min(plot, full + 6) : full) * p;
      if (mine) youAt = (i, h, p);
      if (h <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * (w + _gap), size.height - h, w, h),
          r,
        ),
        Paint()..color = mine ? look.ink : barColor,
      );
    }
    // The tag goes on after every bar, so no neighbour is drawn over it.
    final mark = youAt;
    if (tag != null && mark != null && mark.$2 > 0) {
      final (i, h, p) = mark;
      final cx = i * (w + _gap) + w / 2;
      const pad = 4.0;
      final bw = tag.width + pad * 2;
      final left = math.min(
        math.max(0.0, cx - bw / 2),
        math.max(0.0, size.width - bw),
      );
      final y = size.height - h - tag.height - 6;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, y, bw, tag.height + 2),
          const Radius.circular(4),
        ),
        Paint()..color = look.ink.withValues(alpha: p.clamp(0.0, 1.0)),
      );
      tag.paint(canvas, Offset(left + pad, y + 1));
    }
    tag?.dispose();
  }

  @override
  bool shouldRepaint(_PackPainter old) =>
      old.t != t ||
      !listEquals(old.bars, bars) ||
      old.you != you ||
      old.barColor != barColor ||
      old.youLabel != youLabel ||
      old.beat != beat ||
      old.look != look ||
      old.scaler != scaler;
}

class _LanePainter extends CustomPainter {
  _LanePainter({
    required this.marks,
    required this.sides,
    required this.look,
    required this.scaler,
    required this.beat,
    required this.t,
  });

  final List<LaneMark> marks;

  /// Each label above (true) or below its dot; null draws no labels (the
  /// key under the rail has them).
  final List<bool>? sides;
  final VisualLook look;
  final TextScaler scaler;
  final VisualBeat beat;
  final double t;

  static const double _dot = 7;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, y - 2, size.width, 4),
        const Radius.circular(2),
      ),
      Paint()..color = look.rail,
    );
    final n = marks.length;
    final xs = laneDots(
      [for (final m in marks) m.value],
      size.width,
      dot: _dot,
    );
    final at = laneSlide(xs, t, from: _dot, moment: beat != VisualBeat.calm);
    for (var i = 0; i < n; i++) {
      final m = marks[i];
      final x = at[i];
      // Its label comes once it is most of the way there.
      final p = xs[i] <= _dot ? t : (x - _dot) / (xs[i] - _dot);
      canvas.drawCircle(Offset(x, y), _dot + 2, Paint()..color = look.surface);
      canvas.drawCircle(Offset(x, y), _dot, Paint()..color = m.color);
      final side = sides?[i];
      if (side == null || p < 0.6) continue;
      final tp = paintText(m.label, look.label, scaler);
      final c = laneLabelCentre(x, tp.width, size.width);
      final ly = side ? y - _dot - 3 - tp.height : y + _dot + 3;
      tp.paint(canvas, Offset(c - tp.width / 2, ly));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(_LanePainter old) =>
      old.t != t ||
      !listEquals(old.marks, marks) ||
      !listEquals(old.sides, sides) ||
      old.beat != beat ||
      old.look != look ||
      old.scaler != scaler;
}
