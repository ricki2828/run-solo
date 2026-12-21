import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/motion.dart';
import 'rolling_number.dart' show kRollingNumbers;

/// The boards card spark-bars (LB3c, mockup frame 1): the board's last 8
/// results, one bar each, oldest to newest. The best bar is Arc, the newest
/// is ink, the rest are muted. Height is the result's standing: the best
/// nearly reaches the top, the worst sits on a cropped baseline (10% of the
/// height), so small differences stay visible on a long-running board.
class BoardSpark extends StatefulWidget {
  const BoardSpark({
    super.key,
    required this.values,
    required this.lowerBetter,
    required this.best,
    required this.bestColor,
    required this.newestColor,
    required this.barColor,
    this.height = 40,
  });

  /// Oldest to newest, at most 8 (the board's raw metric per entry).
  final List<double> values;

  /// Time and pace boards: lower is better. VO2 and distance boards: higher.
  final bool lowerBetter;

  /// The board's best metric: that bar takes [bestColor].
  final double best;
  final Color bestColor;
  final Color newestColor;
  final Color barColor;
  final double height;

  /// One bar's rise, and the gap between neighbours (left to right).
  static const Duration rise = Duration(milliseconds: 320);
  static const Duration stagger = Duration(milliseconds: 40);

  @override
  State<BoardSpark> createState() => _BoardSparkState();
}

/// The bars draw in once, left to right, the first time the spark is shown:
/// each bar grows from the baseline (a paint-time scale on one repaint layer,
/// no layout). Reduced motion, or [kRollingNumbers] off (tests): the settled
/// bars at once.
class _BoardSparkState extends State<BoardSpark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = !kRollingNumbers || MediaQuery.disableAnimationsOf(context);
    // Reduced motion arriving while a muted (hidden-tab) draw-in is pending.
    if (_started) {
      if (still && _c.isAnimating) _c.value = 1;
      return;
    }
    _started = true;
    if (still || widget.values.length < 2) {
      _c.value = 1;
      return;
    }
    _c.duration =
        BoardSpark.rise + BoardSpark.stagger * (widget.values.length - 1);
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return SizedBox(
      height: w.height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: BoardSparkPainter(
            values: w.values,
            lowerBetter: w.lowerBetter,
            best: w.best,
            bestColor: w.bestColor,
            newestColor: w.newestColor,
            barColor: w.barColor,
            draw: _c,
          ),
        ),
      ),
    );
  }
}

class BoardSparkPainter extends CustomPainter {
  BoardSparkPainter({
    required this.values,
    required this.lowerBetter,
    required this.best,
    required this.bestColor,
    required this.newestColor,
    required this.barColor,
    this.draw,
  }) : super(repaint: draw);

  /// 0..1 across the whole draw-in; null or 1: every bar is full height.
  final Animation<double>? draw;

  final List<double> values;
  final bool lowerBetter;
  final double best;
  final Color bestColor;
  final Color newestColor;
  final Color barColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width <= 0 || size.height <= 0) return;
    final n = values.length;
    final slot = size.width / n;
    final barW = math.min(9.0, slot * 0.6);
    // Goodness: bigger is a better result, so all boards read the same way.
    final good = [for (final v in values) lowerBetter ? -v : v];
    final gBest = good.reduce(math.max);
    final gWorst = good.reduce(math.min);
    final span = gBest - gWorst;
    final paint = Paint()..style = PaintingStyle.fill;
    // Cyan means "best": a level pile of more than two keeps it for none.
    final bestHeld = values.where((v) => v == best).length <= 2;
    // With a best bar in view the rest are muted so it pops.
    final muted = bestHeld ? barColor.withValues(alpha: 0.55) : barColor;
    final t = draw?.value ?? 1;
    final total = BoardSpark.rise + BoardSpark.stagger * (n - 1);
    final elapsedMs = t * total.inMilliseconds;
    for (var i = 0; i < n; i++) {
      // Each bar's own 0..1, staggered left to right.
      final local =
          ((elapsedMs - i * BoardSpark.stagger.inMilliseconds) /
                  BoardSpark.rise.inMilliseconds)
              .clamp(0.0, 1.0);
      final grow = t >= 1 ? 1.0 : MotionCurves.standard.transform(local);
      if (grow <= 0) continue;
      // Cropped baseline: the worst entry keeps 10% of the height, the best
      // stops 6% short of the top. All-equal results sit mid-height.
      final frac = span == 0 ? 0.55 : 0.10 + 0.84 * (good[i] - gWorst) / span;
      final h = math.max(2.0, size.height * frac) * grow;
      final x = slot * i + (slot - barW) / 2;
      final rect = Rect.fromLTWH(x, size.height - h, barW, h);
      paint.color = bestHeld && values[i] == best
          ? bestColor
          : i == n - 1
          ? newestColor
          : muted;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(BoardSparkPainter old) =>
      old.draw != draw ||
      old.values != values ||
      old.lowerBetter != lowerBetter ||
      old.best != best ||
      old.bestColor != bestColor ||
      old.newestColor != newestColor ||
      old.barColor != barColor;
}
