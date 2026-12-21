import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/motion.dart';

/// A selection indicator that glides between [count] equal cells instead of
/// snapping: one [pill] sized to a cell, moved by a spring (transform only).
/// [builder] draws the cells over it and gets [pos], the pill's position in
/// cell units (0 .. count-1, fractional mid-glide), so a label can fade its
/// colour as the pill passes: `1 - (pos - i).abs().clamp(0, 1)` is cell i's
/// "how selected" amount.
///
/// Reduced motion: the pill jumps. The first frame is at [index], no glide.
class GlideSelector extends StatefulWidget {
  const GlideSelector({
    super.key,
    required this.count,
    required this.index,
    required this.pill,
    required this.builder,
  });

  final int count;
  final int index;
  final Widget pill;
  final Widget Function(BuildContext context, double pos) builder;

  /// How selected cell [i] is while the pill is at [pos]: 1 under it, 0 a
  /// full cell away.
  static double amount(double pos, int i) =>
      (1 - (pos - i).abs()).clamp(0.0, 1.0);

  @override
  State<GlideSelector> createState() => _GlideSelectorState();
}

class _GlideSelectorState extends State<GlideSelector>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  @override
  void didUpdateWidget(GlideSelector old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    final target = widget.index.toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pos.value = target;
      return;
    }
    final s = MotionSprings.sheet;
    _pos.animateWith(
      SpringSimulation(
        SpringDescription(
          mass: s.mass,
          stiffness: s.stiffness,
          damping: s.damping,
        ),
        _pos.value,
        target,
        _pos.velocity,
        snapToEnd: true,
      ),
    );
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cell = box.maxWidth / widget.count;
        return AnimatedBuilder(
          animation: _pos,
          builder: (context, _) {
            // A spring can overshoot a little; keep the pill inside the row.
            final pos = _pos.value.clamp(-0.15, widget.count - 0.85);
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: cell,
                  child: RepaintBoundary(
                    child: Transform.translate(
                      offset: Offset(pos * cell, 0),
                      child: widget.pill,
                    ),
                  ),
                ),
                widget.builder(context, pos),
              ],
            );
          },
        );
      },
    );
  }
}
