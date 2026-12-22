import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../app/services.dart';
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

  /// A light selection click when a press lifts inside the touch slop (a
  /// tap, not a scroll), unless Haptics is off in Settings.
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
  int? _pointer;

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  void _springTo(double target) {
    if (_reduced) {
      _scale.value = 1;
      return;
    }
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
        snapToEnd: true,
      ),
    );
  }

  void _press(PointerDownEvent e) {
    if (_pointer != null) return; // one finger at a time
    _pointer = e.pointer;
    _down = e.position;
    _springTo(widget.scale);
  }

  void _move(PointerMoveEvent e) {
    final d = _down;
    if (e.pointer == _pointer &&
        d != null &&
        (e.position - d).distance > _slop) {
      _let(go: false);
    }
  }

  void _up(PointerUpEvent e) {
    if (e.pointer == _pointer) _let(go: true);
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _let(go: false);
  }

  /// Back to rest; [go]: the press was a tap, so click.
  void _let({required bool go}) {
    // A card removed under the finger still gets the release.
    if (_pointer == null || !mounted) return;
    _pointer = null;
    _down = null;
    _springTo(1);
    if (go && widget.haptic) {
      final on =
          context
              .getInheritedWidgetOfExactType<AppServicesScope>()
              ?.services
              .settings
              .settings
              .haptics ??
          true;
      if (on) HapticFeedback.selectionClick();
    }
  }

  @override
  void didUpdateWidget(Pressable old) {
    super.didUpdateWidget(old);
    if (!widget.enabled && old.enabled) {
      // The listener is gone with no up/cancel: rest at once.
      _pointer = null;
      _down = null;
      _scale.stop();
      _scale.value = 1;
    }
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
      onPointerUp: _up,
      onPointerCancel: _cancel,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}
