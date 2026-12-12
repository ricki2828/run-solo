import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// One block of a session's skyline: [width] in any unit (seconds), [level]
/// 0..1 of the stamp's height (effort), in [color].
@immutable
class SkylineBlock {
  const SkylineBlock({
    required this.width,
    required this.level,
    required this.color,
  });
  final double width;
  final double level;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is SkylineBlock &&
      other.width == width &&
      other.level == level &&
      other.color == color;

  @override
  int get hashCode => Object.hash(width, level, color);
}

/// [points] fitted into [size] less [pad] on every side, keeping their
/// shape (one scale for x and y) and centred. Fewer than two points, or
/// all in one place, gives them all at the centre. Points that are not
/// numbers are left out.
List<Offset> fitTrace(List<Offset> raw, Size size, {double pad = 4}) {
  final points = [
    for (final p in raw)
      if (p.dx.isFinite && p.dy.isFinite) p,
  ];
  if (points.isEmpty) return const [];
  var x0 = double.infinity, y0 = double.infinity;
  var x1 = -double.infinity, y1 = -double.infinity;
  for (final p in points) {
    x0 = math.min(x0, p.dx);
    y0 = math.min(y0, p.dy);
    x1 = math.max(x1, p.dx);
    y1 = math.max(y1, p.dy);
  }
  final bw = x1 - x0, bh = y1 - y0;
  final c = size.center(Offset.zero);
  if (bw <= 0 && bh <= 0) return [for (final _ in points) c];
  final s = math.min(
    bw <= 0 ? double.infinity : (size.width - 2 * pad) / bw,
    bh <= 0 ? double.infinity : (size.height - 2 * pad) / bh,
  );
  final mid = Offset((x0 + x1) / 2, (y0 + y1) / 2);
  return [for (final p in points) c + (p - mid) * s];
}

/// A stamp's route is at most [cap] points (the motion spec's 60): every
/// k-th of a longer one, always ending on the last.
List<Offset> capRoute(List<Offset> points, {int cap = 60}) {
  if (points.length <= cap || cap < 2) return points;
  final step = (points.length - 1) / (cap - 1);
  return [for (var i = 0; i < cap; i++) points[(i * step).round()]];
}

/// The skyline's blocks as rects in [size]: widths in proportion with
/// [gap] between, bottoms on the floor, a level of 0 still [minLevel] high.
/// A block whose width is not a positive number is left out; a level that
/// is not a number is the floor's.
List<Rect> skylineRects(
  List<SkylineBlock> blocks,
  Size size, {
  double gap = 3,
  double minLevel = 0.12,
}) {
  final live = liveBlocks(blocks);
  if (live.isEmpty) return const [];
  final total = live.fold(0.0, (a, b) => a + b.width);
  final room = math.max(0.0, size.width - gap * (live.length - 1));
  final out = <Rect>[];
  var x = 0.0;
  for (final b in live) {
    final w = b.width / total * room;
    final h =
        size.height * (b.level.isNaN ? 0.0 : b.level).clamp(minLevel, 1.0);
    out.add(Rect.fromLTWH(x, size.height - h, w, h));
    x += w + gap;
  }
  return out;
}

/// The blocks a skyline draws: a real, positive width.
List<SkylineBlock> liveBlocks(List<SkylineBlock> blocks) => [
  for (final b in blocks)
    if (b.width.isFinite && b.width > 0) b,
];

/// 3. Trace stamp: a session's shape in one small vector, either a route
/// ([TraceStamp.route], north up) or an interval skyline
/// ([TraceStamp.skyline]). Calm: there, fading in (220 ms). Moment: the
/// route draws itself behind a haloed rider, or the blocks rise in turn
/// (780 ms). Sparse (nothing to draw): a dotted rail from a start pin.
class TraceStamp extends StatelessWidget {
  const TraceStamp.route({
    super.key,
    required List<Offset> this.points,
    this.color,
    this.height = 56,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  }) : blocks = null;

  const TraceStamp.skyline({
    super.key,
    required List<SkylineBlock> this.blocks,
    this.height = 56,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  }) : points = null,
       color = null;

  final List<Offset>? points;
  final List<SkylineBlock>? blocks;

  /// The route's stroke; the look's ink when null.
  final Color? color;
  final double height;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 780);

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final raw = points;
    final route = raw == null ? null : capRoute(raw);
    return visualSemantics(
      semanticLabel,
      SizedBox(
        height: height,
        width: double.infinity,
        child: VisualClock(
          beat: beat,
          moment: moment,
          play: play,
          t: t,
          builder: (context, t) => CustomPaint(
            painter: _TracePainter(
              points: route,
              blocks: blocks,
              color: color ?? l.ink,
              look: l,
              beat: beat,
              t: t,
            ),
          ),
        ),
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  _TracePainter({
    required this.points,
    required this.blocks,
    required this.color,
    required this.look,
    required this.beat,
    required this.t,
  });

  final List<Offset>? points;
  final List<SkylineBlock>? blocks;
  final Color color;
  final VisualLook look;
  final VisualBeat beat;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final route = points;
    final sky = blocks;
    if (route != null && _hasShape(route)) {
      _route(canvas, size, route);
    } else if (sky != null && skylineRects(sky, size).isNotEmpty) {
      _skyline(canvas, size, sky);
    } else {
      _rail(canvas, size);
    }
  }

  /// Two or more distinct real points; one place (a treadmill's GPS) is
  /// the sparse rail, not a dot.
  static bool _hasShape(List<Offset> route) {
    Offset? first;
    for (final p in route) {
      if (!p.dx.isFinite || !p.dy.isFinite) continue;
      if (first == null) {
        first = p;
      } else if (p != first) {
        return true;
      }
    }
    return false;
  }

  void _route(Canvas canvas, Size size, List<Offset> route) {
    final pts = fitTrace(route, size, pad: 6);
    final path = Path()..addPolygon(pts, false);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final pin = Paint()..color = look.ink;
    if (beat == VisualBeat.calm) {
      final a = outCubic(t);
      canvas.drawPath(path, stroke..color = color.withValues(alpha: a));
      canvas.drawCircle(
        pts.first,
        3.5,
        pin..color = look.ink.withValues(alpha: a),
      );
      return;
    }
    final p = momentCurve.transform(t);
    ui.PathMetric? metric;
    for (final m in path.computeMetrics()) {
      metric = m;
      break;
    }
    if (metric == null) return;
    final len = metric.length * p;
    canvas.drawPath(metric.extractPath(0, len), stroke..color = color);
    canvas.drawCircle(pts.first, 3.5, pin);
    if (t < 1) {
      final head = metric.getTangentForOffset(len)?.position;
      if (head != null) {
        canvas.drawCircle(
          head,
          6,
          Paint()..color = color.withValues(alpha: 0.25),
        );
        canvas.drawCircle(head, 3, Paint()..color = color);
      }
    }
  }

  void _skyline(Canvas canvas, Size size, List<SkylineBlock> sky) {
    final rects = skylineRects(sky, size);
    final live = liveBlocks(sky);
    final n = rects.length;
    final stagger = n < 2 ? 0.0 : 0.5 / (n - 1);
    for (var i = 0; i < n; i++) {
      final r = rects[i];
      final double p;
      final double a;
      if (beat == VisualBeat.calm) {
        p = 1;
        a = outCubic(t);
      } else {
        p = outBack(seg(t, i * stagger, i * stagger + 0.5), 1.2);
        a = 1;
      }
      final h = r.height * p;
      if (h <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(r.left, r.bottom - h, r.width, h),
          Radius.circular(math.min(4, r.width / 3)),
        ),
        Paint()..color = live[i].color.withValues(alpha: a * live[i].color.a),
      );
    }
  }

  void _rail(Canvas canvas, Size size) {
    final y = size.height / 2;
    // Muted ink, not the rail colour: the rail is too faint on white.
    final dot = Paint()..color = look.inkMuted.withValues(alpha: 0.5);
    for (var x = 14.0; x < size.width; x += 9) {
      canvas.drawCircle(Offset(x, y), 1.8, dot);
    }
    canvas.drawCircle(Offset(5, y), 4, Paint()..color = look.ink);
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.t != t ||
      !listEquals(old.points, points) ||
      !listEquals(old.blocks, blocks) ||
      old.beat != beat ||
      old.color != color ||
      old.look != look;
}
