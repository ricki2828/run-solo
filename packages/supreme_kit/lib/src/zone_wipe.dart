import 'package:flutter/widgets.dart';

import 'one_shot.dart';
import 'tokens.dart';

/// A full-bleed colour behind [child]. When [color] changes, five lanes of
/// the new colour run in from the left, 40 ms apart, then close up into the
/// flood. [child] stays above, whole and readable throughout; the host
/// decides whether the change is worth a buzz.
class ZoneWipe extends StatefulWidget {
  const ZoneWipe({
    super.key,
    required this.color,
    required this.child,
    this.radius = 0,
  });

  final Color color;
  final Widget child;
  final double radius;

  @override
  State<ZoneWipe> createState() => _ZoneWipeState();
}

class _ZoneWipeState extends State<ZoneWipe> {
  static const Duration _total = Duration(milliseconds: 720);
  int _change = 0;
  late Color _from = widget.color;

  @override
  void didUpdateWidget(ZoneWipe old) {
    super.didUpdateWidget(old);
    if (old.color == widget.color) return;
    _from = old.color;
    _change++;
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(widget.radius),
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: OneShot(
              total: _total,
              trigger: _change == 0 ? null : _change,
              builder: (context, ms) => AnimatedBuilder(
                animation: ms,
                builder: (context, _) => CustomPaint(
                  painter: ZoneWipePainter(_from, widget.color, ms.value),
                ),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    ),
  );
}

class ZoneWipePainter extends CustomPainter {
  const ZoneWipePainter(this.from, this.to, this.ms);

  final Color from;
  final Color to;
  final double ms;

  static const double _run = 560;
  static const int _lanes = 5;

  /// Lane [i]: how much of the width it covers, and of its fifth.
  static (double, double) lane(int i, double ms) {
    final delay = SupremeMotion.zoneGap.inMilliseconds * i * 1.0;
    final t = phase(ms, delay, _run, Curves.linear);
    if (t < 0.72) return (SupremeMotion.standard.transform(t / 0.72), 0.84);
    final close = SupremeMotion.standard.transform((t - 0.72) / 0.28);
    return (1.0, 0.84 + (1.02 - 0.84) * close);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    if (ms >= _run + SupremeMotion.zoneGap.inMilliseconds * (_lanes - 1)) {
      canvas.drawRect(whole, Paint()..color = to);
      return;
    }
    canvas.drawRect(whole, Paint()..color = from);
    final paint = Paint()..color = to;
    final fifth = size.height / _lanes;
    for (var i = 0; i < _lanes; i++) {
      final (across, tall) = lane(i, ms);
      final h = fifth * tall;
      canvas.drawRect(
        Rect.fromLTWH(0, fifth * (i + 0.5) - h / 2, size.width * across, h),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(ZoneWipePainter old) =>
      old.from != from || old.to != to || old.ms != ms;
}
