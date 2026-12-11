/// The companion's Telegram "moment" loops (render/motion/loop.py), played
/// once in the app: a route drawing itself on in its zone colours behind a
/// head dot, bars rising one after another, the zone strip sweeping left to
/// right, a burst behind a best, ticks landing as a count climbs.
///
/// The server loops are 6 s, dark, and loop forever. Here each move plays
/// ONCE when it is first seen, then rests on its final frame (the loop's
/// "held" still); reduced motion shows that still at once. Every painter
/// takes a progress `t` from 0 to 1, so a golden can pin any frame.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// [x] from [a] to [b] as 0..1 (loop.py `seg`).
double seg(double x, double a, double b) =>
    b <= a ? (x >= b ? 1.0 : 0.0) : ((x - a) / (b - a)).clamp(0.0, 1.0);

double outCubic(double x) => 1 - math.pow(1 - x, 3).toDouble();

double inOutCubic(double x) =>
    x < 0.5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3).toDouble() / 2;

/// Overshoots a little before it settles (a bar landing).
double outBack(double x, [double s = 1.6]) {
  final c3 = s + 1;
  return 1 + c3 * math.pow(x - 1, 3) + s * math.pow(x - 1, 2);
}

/// Runs [builder] with a progress from 0 to 1, ONCE: from the first frame
/// [play] is true, over [duration], then held at 1 for good. Reduced motion
/// (the system's or the app's setting) gives 1 at once. Nothing repeats, so
/// it never keeps a screen awake or a `pumpAndSettle` waiting; a hidden tab
/// stops its ticker, so it waits there too.
class PlayOnce extends StatefulWidget {
  const PlayOnce({
    super.key,
    required this.play,
    required this.duration,
    required this.builder,
  });

  final bool play;
  final Duration duration;
  final Widget Function(BuildContext context, double t) builder;

  @override
  State<PlayOnce> createState() => _PlayOnceState();
}

class _PlayOnceState extends State<PlayOnce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeStart();
  }

  @override
  void didUpdateWidget(PlayOnce old) {
    super.didUpdateWidget(old);
    _maybeStart();
  }

  void _maybeStart() {
    if (_started || !widget.play) return;
    // Hidden (a route on top, an offstage tab): wait to be seen. A muted
    // ticker still runs the clock, so the move would end unseen, and the run
    // just finished is the moment it is for.
    if (!TickerMode.valuesOf(context).enabled) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.builder(context, 1);
    }
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => widget.builder(context, _c.value),
    );
  }
}

/// A number rising out of its line (loop.py `Hero.draw`): revealed from the
/// baseline up, the digits final from the first pixel. Layout never moves.
class RiseReveal extends StatelessWidget {
  const RiseReveal({super.key, required this.p, required this.child});

  /// 0 hidden, 1 whole.
  final double p;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (p >= 1) return child;
    return ClipRect(
      clipper: _FromBottom(outCubic(p.clamp(0.0, 1.0))),
      child: child,
    );
  }
}

class _FromBottom extends CustomClipper<Rect> {
  _FromBottom(this.p);
  final double p;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, size.height * (1 - p), size.width, size.height);

  @override
  bool shouldReclip(_FromBottom old) => old.p != p;
}

/// Fades and lifts a small figure in (loop.py `stats_row`).
class LiftIn extends StatelessWidget {
  const LiftIn({super.key, required this.p, required this.child});
  final double p;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (p >= 1) return child;
    final a = outCubic(p.clamp(0.0, 1.0));
    return Opacity(
      opacity: a,
      child: Transform.translate(offset: Offset(0, (1 - a) * 6), child: child),
    );
  }
}

/// A route in unit-free coordinates, its segments coloured (by zone, or the
/// run type's colour), with the paths built once per size: a frame only
/// extracts the part being drawn.
class RouteReplay {
  RouteReplay(this.points, this.colors)
    : assert(points.length >= 2),
      assert(colors.length == points.length - 1);

  /// North up, x east, y south; any scale.
  final List<Offset> points;

  /// One per segment (`points[i]` to `points[i + 1]`).
  final List<Color> colors;

  Size? _size;
  late Path _whole;
  late List<_RouteRun> _runs;
  late double _total;
  late Offset _start;

  void _layout(Size size, double pad) {
    if (_size == size) return;
    _size = size;
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = -double.infinity, y1 = -double.infinity;
    for (final p in points) {
      x0 = math.min(x0, p.dx);
      y0 = math.min(y0, p.dy);
      x1 = math.max(x1, p.dx);
      y1 = math.max(y1, p.dy);
    }
    final bw = math.max(x1 - x0, 1e-9), bh = math.max(y1 - y0, 1e-9);
    final s = math.min(
      (size.width - 2 * pad) / bw,
      (size.height - 2 * pad) / bh,
    );
    final ox = (size.width - bw * s) / 2, oy = (size.height - bh * s) / 2;
    Offset fit(Offset p) => Offset(ox + (p.dx - x0) * s, oy + (p.dy - y0) * s);
    final pts = [for (final p in points) fit(p)];
    _start = pts.first;
    _whole = Path()..addPolygon(pts, false);
    _runs = [];
    _total = 0;
    var i = 0;
    while (i < colors.length) {
      var j = i;
      while (j + 1 < colors.length && colors[j + 1] == colors[i]) {
        j++;
      }
      final path = Path()..addPolygon(pts.sublist(i, j + 2), false);
      final metrics = path.computeMetrics().toList();
      final length = metrics.fold(0.0, (a, m) => a + m.length);
      if (metrics.isNotEmpty) {
        _runs.add(_RouteRun(path, metrics.first, colors[i], _total));
        _total += length;
      }
      i = j + 1;
    }
  }
}

class _RouteRun {
  _RouteRun(this.path, this.metric, this.color, this.start);
  final Path path;
  final ui.PathMetric metric;
  final Color color;
  final double start;
}

/// [RouteReplay] drawn to [t]: a hairline of the whole route first, then the
/// coloured line over it with a glowing head dot (loop.py `RouteLayers`).
class RouteReplayPainter extends CustomPainter {
  RouteReplayPainter({
    required this.route,
    required this.t,
    required this.ground,
    required this.head,
    required this.headRing,
    this.stroke = 3.5,
  });

  final RouteReplay route;
  final double t;
  final Color ground;
  final Color head;
  final Color headRing;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    route._layout(size, stroke * 2 + 4);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      route._whole,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..color = ground,
    );
    final p = inOutCubic(seg(t, 0, 0.9));
    final drawn = route._total * p;
    Offset? tip;
    Color? tipColor;
    for (final r in route._runs) {
      if (r.start >= drawn) break;
      line
        ..color = r.color
        ..strokeWidth = stroke;
      final part = drawn - r.start;
      if (part >= r.metric.length) {
        canvas.drawPath(r.path, line);
      } else {
        canvas.drawPath(r.metric.extractPath(0, part), line);
        tip = r.metric.getTangentForOffset(part)?.position;
        tipColor = r.color;
      }
    }
    // The start, then the head while it runs.
    canvas.drawCircle(route._start, stroke * 0.9, Paint()..color = head);
    if (tip != null && p > 0 && p < 1) {
      canvas.drawCircle(
        tip,
        stroke * 3,
        Paint()
          ..color = tipColor!.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      canvas.drawCircle(tip, stroke * 1.4, Paint()..color = headRing);
      canvas.drawCircle(tip, stroke * 0.9, Paint()..color = head);
    }
  }

  @override
  bool shouldRepaint(RouteReplayPainter old) =>
      old.t != t || old.route != route || old.ground != ground;
}

/// Bars rising one after another, taller = faster, then a dashed line at the
/// average sweeps across (loop.py `_bars`). [paces] in s/km; a null leaves
/// its slot empty.
class PaceBarsPainter extends CustomPainter {
  PaceBarsPainter({
    required this.paces,
    required this.colors,
    required this.t,
    required this.avgColor,
    this.avg,
  });

  final List<double?> paces;
  final List<Color> colors;
  final double? avg;
  final Color avgColor;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final known = paces.nonNulls.toList();
    if (known.isEmpty) return;
    final n = paces.length;
    final gap = n <= 8 ? 4.0 : (n <= 20 ? 2.0 : 1.0);
    final bw = (size.width - gap * (n - 1)) / n;
    final tmax = known.reduce(math.max), tmin = known.reduce(math.min);
    final room = size.height;
    // Taller = faster, over a 5 s window so near-equal bars read equal.
    double hgt(double secPerKm) =>
        room * 0.3 +
        (tmax + 2.5 - secPerKm) / math.max(5.0, tmax - tmin + 2.5) * room * 0.7;
    final step = math.min(0.08, 0.5 / n);
    for (var i = 0; i < n; i++) {
      final v = paces[i];
      if (v == null) continue;
      final p = outBack(seg(t, 0.02 + i * step, 0.02 + i * step + 0.3));
      if (p <= 0) continue;
      final h = math.max(0.0, hgt(v) * p);
      final x = i * (bw + gap);
      final r = math.min(4.0, bw / 3);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, room - h, bw, h),
          topLeft: Radius.circular(r),
          topRight: Radius.circular(r),
        ),
        Paint()..color = colors[i],
      );
    }
    final a = avg;
    final sweep = inOutCubic(seg(t, 0.7, 0.95));
    if (a != null && sweep > 0) {
      final y = room - hgt(a);
      final dash = Paint()
        ..color = avgColor
        ..strokeWidth = 1.5;
      final end = size.width * sweep;
      for (var x = 0.0; x < end; x += 7) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, end), y), dash);
      }
    }
  }

  @override
  bool shouldRepaint(PaceBarsPainter old) =>
      old.t != t || old.paces != paces || old.colors != colors;
}

/// Time in Z1..Z5 as one bar growing left to right (loop.py `zone_strip`):
/// the line the number rises out of.
class ZoneSweepPainter extends CustomPainter {
  ZoneSweepPainter({
    required this.seconds,
    required this.colors,
    required this.track,
    required this.t,
  });

  /// Z1..Z5.
  final List<double> seconds;
  final List<Color> colors;
  final Color track;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas.drawRRect(r, Paint()..color = track);
    final total = seconds.fold(0.0, (a, s) => a + s);
    if (total <= 0) return;
    canvas.save();
    canvas.clipRRect(r);
    final end = size.width * inOutCubic(t.clamp(0.0, 1.0));
    var x = 0.0;
    for (var z = 0; z < seconds.length; z++) {
      final w = size.width * seconds[z] / total;
      if (w <= 0) continue;
      canvas.drawRect(
        Rect.fromLTRB(x, 0, math.min(x + w, end), size.height),
        Paint()..color = colors[z],
      );
      x += w;
      if (x >= end) break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ZoneSweepPainter old) =>
      old.t != t || old.seconds != seconds;
}

/// Day bars landing one after another, Monday (or the oldest day) first; a
/// day with no run is a stub (loop.py week loop and the run loop's band).
class DayBarsPainter extends CustomPainter {
  DayBarsPainter({
    required this.values,
    required this.highlight,
    required this.color,
    required this.quiet,
    required this.stub,
    required this.t,
  });

  final List<double> values;

  /// The bar drawn in [color]; the others are [quiet].
  final int highlight;
  final Color color;
  final Color quiet;
  final Color stub;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    final slot = size.width / n;
    final bw = slot * 0.62;
    final peak = values.fold(0.0, math.max);
    for (var i = 0; i < n; i++) {
      final x = i * slot + (slot - bw) / 2;
      final d = values[i];
      if (d <= 0 || peak <= 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - 3, bw, 3),
            const Radius.circular(1.5),
          ),
          Paint()..color = stub,
        );
        continue;
      }
      final p = outCubic(seg(t, i * 0.06, i * 0.06 + 0.55));
      final h = math.max(size.height * d / peak, 4.0) * p;
      if (h <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, size.height - h, bw, h),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        ),
        Paint()..color = i == highlight ? color : quiet,
      );
    }
  }

  @override
  bool shouldRepaint(DayBarsPainter old) => old.t != t || old.values != values;
}

/// Dots landing on a 0-100 track, one after another (the lanes' places in
/// their age band). The first is the strongest and drawn larger.
class TrackDotsPainter extends CustomPainter {
  TrackDotsPainter({
    required this.dots,
    required this.track,
    required this.ring,
    required this.t,
  });

  /// (0-100, colour), strongest first.
  final List<(int, Color)> dots;
  final Color track;
  final Color ring;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    const pad = 9.0;
    final w = size.width - 2 * pad;
    final grow = inOutCubic(seg(t, 0, 0.4));
    canvas.drawLine(
      Offset(pad, cy),
      Offset(pad + w * grow, cy),
      Paint()
        ..color = track
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    // Weakest first, so the strongest lands last and on top.
    for (var k = dots.length - 1; k >= 0; k--) {
      final (pct, color) = dots[k];
      final order = dots.length - 1 - k;
      final p = outBack(seg(t, 0.3 + order * 0.12, 0.6 + order * 0.12), 2.2);
      if (p <= 0) continue;
      final x = pad + w * pct.clamp(0, 100) / 100;
      final r = (k == 0 ? 8.0 : 5.5) * p;
      canvas.drawCircle(Offset(x, cy), r + 1.5, Paint()..color = ring);
      canvas.drawCircle(Offset(x, cy), r, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(TrackDotsPainter old) => old.t != t || old.dots != dots;
}

/// A row of ticks landing as a count climbs (loop.py milestone): each tick
/// moves from [from] to [to] along the row.
class TicksPainter extends CustomPainter {
  TicksPainter({
    required this.t,
    required this.from,
    required this.to,
    this.count = 40,
  });

  final double t;
  final Color from;
  final Color to;
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final tw = size.width / count;
    final shown = (count * t.clamp(0.0, 1.0)).floor();
    for (var i = 0; i < shown; i++) {
      canvas.drawRect(
        Rect.fromLTWH(i * tw, 0, math.max(1.5, tw * 0.55), size.height),
        Paint()..color = Color.lerp(from, to, i / count)!,
      );
    }
  }

  @override
  bool shouldRepaint(TicksPainter old) => old.t != t;
}

/// Three rings opening out behind a best (loop.py `_pb` burst), then gone.
class BurstPainter extends CustomPainter {
  BurstPainter({required this.t, required this.color, required this.centre});

  final double t;
  final Color color;

  /// Where the rings open, as a fraction of the size.
  final Alignment centre;

  @override
  void paint(Canvas canvas, Size size) {
    final c = centre.alongSize(size);
    for (var k = 0; k < 3; k++) {
      // Every ring is gone by t = 1: the rest frame is clean.
      final p = seg(t, 0.55 + k * 0.08, 0.85 + k * 0.05);
      if (p <= 0 || p >= 1) continue;
      canvas.drawCircle(
        c,
        // Small: the rings stay around the bar's end, off the text beside it.
        4 + outCubic(p) * (18 + k * 6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 - k * 0.6
          ..color = color.withValues(alpha: (1 - p) * 0.8),
      );
    }
  }

  @override
  bool shouldRepaint(BurstPainter old) => old.t != t;
}
