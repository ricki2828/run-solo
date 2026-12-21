import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// Where each share sits on a belt [width] wide, as (index, start, end):
/// shares in proportion, [gap] between neighbours, nothing for a share of
/// zero or less (or not a number). Empty when nothing has weight (the muted
/// rail).
List<(int, double, double)> beltSpans(
  List<double> weights,
  double width, {
  double gap = 3,
}) {
  final live = [
    for (final (i, w) in weights.indexed)
      if (w.isFinite && w > 0) (i, w),
  ];
  if (live.isEmpty || width <= 0) return const [];
  final total = live.fold(0.0, (a, e) => a + e.$2);
  final room = math.max(0.0, width - gap * (live.length - 1));
  final out = <(int, double, double)>[];
  var x = 0.0;
  for (final (i, w) in live) {
    final len = w / total * room;
    out.add((i, x, x + len));
    x += len + gap;
  }
  return out;
}

/// 2. Effort belt: one pill split into shares (zones, muscles, sleep stages)
/// with no legend. Calm: wiped on left to right (220 ms). Moment: the same
/// unfurl, slower, in order (620 ms). Sparse (no weight): the muted rail, and
/// the host says why beside it. An optional [marker] ticks a point on the
/// belt (the usual), labelled over it.
class EffortBelt extends StatelessWidget {
  const EffortBelt({
    super.key,
    required this.weights,
    required this.colors,
    this.marker,
    this.markerLabel,
    this.thickness = 12,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  }) : assert(weights.length == colors.length);

  final List<double> weights;
  final List<Color> colors;

  /// 0..1 along the belt; null for none.
  final double? marker;
  final String? markerLabel;
  final double thickness;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 620);

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final mark = marker != null && marker!.isFinite ? marker : null;
    final label = markerLabel == null || mark == null
        ? null
        : paintText(markerLabel!, l.label, scaler);
    final head = label == null ? 0.0 : label.height + 3;
    label?.dispose();
    return visualSemantics(
      semanticLabel,
      paintedWords(
        [if (label != null) markerLabel!],
        SizedBox(
          height: head + thickness + (mark == null ? 0 : 3),
          width: double.infinity,
          child: VisualClock(
            beat: beat,
            moment: moment,
            play: play,
            t: t,
            builder: (context, t) => CustomPaint(
              painter: _BeltPainter(
                weights: weights,
                colors: colors,
                marker: mark,
                markerLabel: markerLabel,
                head: head,
                thickness: thickness,
                look: l,
                scaler: scaler,
                p: beat == VisualBeat.calm
                    ? outCubic(t)
                    : momentCurve.transform(t),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BeltPainter extends CustomPainter {
  _BeltPainter({
    required this.weights,
    required this.colors,
    required this.marker,
    required this.markerLabel,
    required this.head,
    required this.thickness,
    required this.look,
    required this.scaler,
    required this.p,
  });

  final List<double> weights;
  final List<Color> colors;
  final double? marker;
  final String? markerLabel;
  final double head;
  final double thickness;
  final VisualLook look;
  final TextScaler scaler;
  final double p;

  @override
  void paint(Canvas canvas, Size size) {
    final top = head;
    final r = Radius.circular(thickness / 2);
    final spans = beltSpans(weights, size.width);
    if (spans.isEmpty) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, top, size.width, thickness),
          r,
        ),
        Paint()..color = look.rail,
      );
    }
    // The belt's leading edge; each share grows from its own left edge, so
    // its head stays round.
    final edge = size.width * p;
    for (final (i, a, b) in spans) {
      if (edge <= a) break;
      final end = math.min(b, edge);
      if (end - a < 0.5) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(a, top, end, top + thickness), r),
        Paint()..color = colors[i],
      );
    }
    final m = marker;
    if (m != null) {
      final x = (m.clamp(0.0, 1.0)) * size.width;
      canvas.drawLine(
        Offset(x, top - 2),
        Offset(x, top + thickness + 3),
        Paint()
          ..color = look.ink
          ..strokeWidth = 2,
      );
      if (markerLabel case final text?) {
        final tp = paintText(text, look.label, scaler);
        final lx = math.min(
          math.max(0.0, x - tp.width / 2),
          math.max(0.0, size.width - tp.width),
        );
        tp.paint(canvas, Offset(lx, 0));
        tp.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(_BeltPainter old) =>
      old.p != p ||
      !listEquals(old.weights, weights) ||
      !listEquals(old.colors, colors) ||
      old.marker != marker ||
      old.markerLabel != markerLabel ||
      old.head != head ||
      old.thickness != thickness ||
      old.look != look ||
      old.scaler != scaler;
}
