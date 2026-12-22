import 'package:flutter/material.dart';

import 'haptics.dart';
import 'lane_line.dart';
import 'one_shot.dart';
import 'tokens.dart';

/// A button that gives when tapped (96 per cent and back in 240 ms) while two
/// lanes run one lap inside its edge. No [lapColors]: it only gives.
class LanePressable extends StatefulWidget {
  const LanePressable({
    super.key,
    required this.onTap,
    required this.color,
    required this.child,
    this.lapColors = const [],
    this.radius = 16,
    this.minHeight = 64,
    this.width,
    this.haptic = SupremeHaptic.done,
    this.trigger,
    this.semanticLabel,
  }) : assert(minHeight >= 48, 'a touch target is at least 48 px');

  /// Null: dimmed and not tappable.
  final VoidCallback? onTap;
  final Color color;
  final Widget child;

  /// The outer lane, then the inner one.
  final List<Color> lapColors;
  final double radius;
  final double minHeight;

  /// Null: as wide as it is given.
  final double? width;

  /// Null: the host buzzes itself.
  final SupremeHaptic? haptic;

  /// A new value plays the button without a tap (a demo): no buzz, no call.
  final Object? trigger;

  /// Read in place of [child].
  final String? semanticLabel;

  @override
  State<LanePressable> createState() => _LanePressableState();
}

class _LanePressableState extends State<LanePressable> {
  static const double _lap = 560;
  static const double _gap = 60;
  int _taps = 0;

  void _tap() {
    setState(() => _taps++);
    final haptic = widget.haptic;
    if (haptic != null) SupremeHaptics.play(haptic);
    widget.onTap?.call();
  }

  /// Down to 0.96 by a third of the way, then back.
  static double _give(double ms) {
    final t = phase(ms, 0, 240, SupremeMotion.standard);
    return t < 0.35 ? 1 - 0.04 * t / 0.35 : 0.96 + 0.04 * (t - 0.35) / 0.65;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final colors = widget.lapColors;
    final width = widget.width;
    final total = colors.isEmpty ? 240.0 : _lap + _gap * (colors.length - 1);
    Widget face = DecoratedBox(
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(widget.radius),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: widget.minHeight,
          minWidth: width ?? 0,
          maxWidth: width ?? double.infinity,
        ),
        child: Center(heightFactor: 1, child: widget.child),
      ),
    );
    if (!enabled) face = Opacity(opacity: 0.4, child: face);
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      onTap: enabled ? _tap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? _tap : null,
        child: RepaintBoundary(
          child: OneShot(
            total: Duration(milliseconds: total.toInt()),
            trigger: _taps == 0 && widget.trigger == null
                ? null
                : (_taps, widget.trigger),
            builder: (context, ms) => AnimatedBuilder(
              animation: ms,
              child: face,
              builder: (context, child) => Transform.scale(
                scale: _give(ms.value),
                child: CustomPaint(
                  foregroundPainter: ms.value >= total
                      ? null
                      : _EdgeLap(ms.value, colors, widget.radius),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two lanes run one lap of the button's edge, clockwise from the top left.
class _EdgeLap extends CustomPainter {
  const _EdgeLap(this.ms, this.colors, this.radius);

  final double ms;
  final List<Color> colors;
  final double radius;

  static const double _first = 4.5;
  static const double _step = 5.5;
  static const double _segment = 0.3;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < colors.length; i++) {
      final head = phase(
        ms,
        _LanePressableState._gap * i,
        _LanePressableState._lap,
        SupremeMotion.standard,
      );
      if (head <= 0 || head >= 1) continue;
      final inset = _first + _step * i;
      final start = head * (1 + _segment) - _segment;
      final line = LaneLine(_edge(size, inset, radius - inset));
      canvas.drawPath(
        line.cut(start, start + _segment),
        lanePaint(colors[i], 3),
      );
    }
  }

  /// Written out so that it starts where the design's does: at the top left,
  /// after the corner.
  static Path _edge(Size size, double inset, double r) {
    final right = size.width - inset;
    final bottom = size.height - inset;
    final radius = Radius.circular(r > 0 ? r : 0);
    final k = radius.x;
    return Path()
      ..moveTo(inset + k, inset)
      ..lineTo(right - k, inset)
      ..arcToPoint(Offset(right, inset + k), radius: radius)
      ..lineTo(right, bottom - k)
      ..arcToPoint(Offset(right - k, bottom), radius: radius)
      ..lineTo(inset + k, bottom)
      ..arcToPoint(Offset(inset, bottom - k), radius: radius)
      ..lineTo(inset, inset + k)
      ..arcToPoint(Offset(inset + k, inset), radius: radius);
  }

  @override
  bool shouldRepaint(_EdgeLap old) =>
      old.ms != ms || old.radius != radius || old.colors != colors;
}
