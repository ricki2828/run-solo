import 'dart:math' as math;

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
}

/// For marks at [xs] along a rail (sorted or not), which go above the rail
/// (true) and which below, so neighbours closer than [minGap] never share a
/// side: walking left to right, a mark too close to the last one on its
/// side flips to the other.
List<bool> laneLabelSides(List<double> xs, double minGap) {
  return List<bool>.filled(xs.length, true);
  // ignore: dead_code
  final order = [for (var i = 0; i < xs.length; i++) i]
    ..sort((a, b) => xs[a].compareTo(xs[b]));
  final above = List<bool>.filled(xs.length, true);
  double? lastAbove, lastBelow;
  for (final i in order) {
    final x = xs[i];
    final fitsAbove = lastAbove == null || x - lastAbove >= minGap;
    final fitsBelow = lastBelow == null || x - lastBelow >= minGap;
    // Above first; below when above is crowded and below is not.
    final up = fitsAbove || !fitsBelow;
    above[i] = up;
    if (up) {
      lastAbove = x;
    } else {
      lastBelow = x;
    }
  }
  return above;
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
  }) : marks = null;

  const PackLaneStrip.lanes({
    super.key,
    required List<LaneMark> this.marks,
    this.caption,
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

  /// The runner's bar; null while calibrating.
  final int? you;
  final Color? barColor;
  final String youLabel;
  final List<LaneMark>? marks;
  final String? caption;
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
      return b.isEmpty || you == null || b.every((v) => v <= 0);
    }
    return marks!.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final note = caption;
    var tall = height;
    if (marks != null) {
      // A label row over and under the rail, at the host's text scale.
      final probe = paintText('Ag', l.label, scaler);
      tall = math.max(height, 2 * (probe.height + _LanePainter._dot + 4));
      probe.dispose();
    }
    return visualSemantics(
      semanticLabel,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: tall,
            width: double.infinity,
            child: VisualClock(
              beat: beat,
              moment: moment,
              play: play,
              t: t,
              builder: (context, t) => CustomPaint(
                painter: bars != null
                    ? _PackPainter(
                        bars: _sparse ? packSilhouette(16) : bars!,
                        you: _sparse ? null : you,
                        barColor: _sparse ? l.rail : barColor!,
                        youLabel: youLabel,
                        look: l,
                        scaler: scaler,
                        beat: beat,
                        t: t,
                      )
                    : _LanePainter(
                        marks: marks!,
                        look: l,
                        scaler: scaler,
                        beat: beat,
                        t: t,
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
    final top = bars.fold(0.0, math.max);
    final w = (size.width - _gap * (n - 1)) / n;
    final r = Radius.circular(math.min(3, w / 3));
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
      final full = top <= 0 ? 0.0 : math.max(3.0, bars[i] / top * plot);
      // The runner's bar stands a little over its neighbours.
      final h = (mine ? math.min(plot, full + 6) : full) * p;
      if (h <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * (w + _gap), size.height - h, w, h),
          r,
        ),
        Paint()..color = mine ? look.ink : barColor,
      );
      if (mine && tag != null) {
        final cx = i * (w + _gap) + w / 2;
        final pad = 4.0;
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
    }
    tag?.dispose();
  }

  @override
  bool shouldRepaint(_PackPainter old) =>
      old.t != t ||
      old.bars != bars ||
      old.you != you ||
      old.look != look ||
      old.scaler != scaler;
}

class _LanePainter extends CustomPainter {
  _LanePainter({
    required this.marks,
    required this.look,
    required this.scaler,
    required this.beat,
    required this.t,
  });

  final List<LaneMark> marks;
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
    if (marks.isEmpty) return;
    final w = size.width - 2 * _dot;
    final xs = [
      for (final m in marks) _dot + (m.value.clamp(0.0, 100.0) / 100) * w,
    ];
    final labels = [
      for (final m in marks) paintText(m.label, look.label, scaler),
    ];
    final widest = labels.fold(0.0, (a, l) => math.max(a, l.width));
    final above = laneLabelSides(xs, widest + 6);
    final n = marks.length;
    for (var i = 0; i < n; i++) {
      final p = beat == VisualBeat.calm
          ? outCubic(t)
          : momentCurve.transform(seg(t, i / n * 0.4, i / n * 0.4 + 0.6));
      final x = lerpD(_dot, xs[i], p);
      canvas.drawCircle(Offset(x, y), _dot + 2, Paint()..color = look.surface);
      canvas.drawCircle(Offset(x, y), _dot, Paint()..color = marks[i].color);
      final tp = labels[i];
      final lx = math.min(
        math.max(0.0, x - tp.width / 2),
        math.max(0.0, size.width - tp.width),
      );
      final ly = above[i] ? y - _dot - 3 - tp.height : y + _dot + 3;
      if (p >= 0.6) tp.paint(canvas, Offset(lx, ly));
    }
    for (final l in labels) {
      l.dispose();
    }
  }

  @override
  bool shouldRepaint(_LanePainter old) =>
      old.t != t ||
      old.marks != marks ||
      old.look != look ||
      old.scaler != scaler;
}
