import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/motion.dart';

/// Press feedback for anything tappable (the theme has no ink splash): the
/// child springs to [scale] while a finger is down and back on release, on
/// the compositor (a transform, no layout). It listens to raw pointers, so it
/// never competes with the child's own tap or scroll gestures; a finger that
/// drifts past the touch slop (a scroll) lets go.
///
/// Reduced motion: no scale (the haptic still fires). Same spring as the LAP
/// button ([MotionSprings.tap]).
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = 0.97,
    this.haptic = false,
  });

  final Widget child;

  /// False for a non-interactive child: it is returned as is.
  final bool enabled;
  final double scale;

  /// A light selection click when the finger lands.
  final bool haptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  static const double _slop = 12;

  late final AnimationController _scale = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );
  Offset? _down;

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  void _springTo(double target) {
    if (_reduced) return;
    final s = MotionSprings.tap;
    _scale.animateWith(
      SpringSimulation(
        SpringDescription(
          mass: s.mass,
          stiffness: s.stiffness,
          damping: s.damping,
        ),
        _scale.value,
        target,
        0,
      ),
    );
  }

  void _press(PointerDownEvent e) {
    _down = e.position;
    if (widget.haptic) HapticFeedback.selectionClick();
    _springTo(widget.scale);
  }

  void _move(PointerMoveEvent e) {
    final d = _down;
    if (d != null && (e.position - d).distance > _slop) _release();
  }

  void _release([PointerEvent? _]) {
    if (_down == null) return;
    _down = null;
    _springTo(1);
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _press,
      onPointerMove: _move,
      onPointerUp: _release,
      onPointerCancel: _release,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}
