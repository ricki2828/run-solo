import 'package:flutter/widgets.dart';

import 'one_shot.dart';
import 'tokens.dart';

/// A full-bleed colour behind [child]. When [color] changes, the new colour
/// runs in from the left behind one clean edge: solid to its left, never a
/// stripe of the old colour behind the words (Ricki, 22-Dec-2026). [child]
/// stays above, whole throughout; the host decides whether the change is
/// worth a buzz.
class ZoneWipe extends StatefulWidget {
  const ZoneWipe({
    super.key,
    required this.color,
    required this.child,
    this.radius = 0,
    this.leaving,
  });

  final Color color;
  final Widget child;
  final double radius;

  /// What the old colour is painted as while it leaves; null keeps it as it
  /// was. A host whose words change colour with the ground shades it here, so
  /// they read on both sides of the edge.
  final Color Function(Color old)? leaving;

  @override
  State<ZoneWipe> createState() => _ZoneWipeState();
}

class _ZoneWipeState extends State<ZoneWipe> {
  int _change = 0;
  late Color _from = widget.color;

  @override
  void didUpdateWidget(ZoneWipe old) {
    super.didUpdateWidget(old);
    if (old.color == widget.color) return;
    _from = widget.leaving?.call(old.color) ?? old.color;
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
              total: SupremeMotion.slow,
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

  /// How much of the width the new colour covers at [ms].
  static double front(double ms) => phase(
    ms,
    0,
    SupremeMotion.slow.inMilliseconds * 1.0,
    SupremeMotion.standard,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final across = front(ms);
    // At rest only the new colour: under it the old one would show through
    // the smoothed corners.
    if (across < 1) {
      canvas.drawRect(Offset.zero & size, Paint()..color = from);
    }
    final edge = size.width * across;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, edge, size.height * 0.8),
      Paint()..color = to,
    );
  }

  @override
  bool shouldRepaint(ZoneWipePainter old) =>
      old.from != from || old.to != to || old.ms != ms;
}
