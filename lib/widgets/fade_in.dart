import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// An animation value clamped to 0..1, for a [FadeTransition] driven by a
/// curve that overshoots.
class Clamp01 extends Animatable<double> {
  const Clamp01();
  @override
  double transform(double t) => t.clamp(0.0, 1.0);
}

/// Fades [child] in once when it is first built (a new [key] fades again),
/// with a [FadeTransition], so the child is not re-composited through an
/// `Opacity` layer every frame. [animate] false shows it at once.
class FadeIn extends StatefulWidget {
  const FadeIn({
    super.key,
    required this.child,
    this.duration = MotionDurations.base,
    this.curve = MotionCurves.standard,
    this.animate = true,
  });

  final Widget child;
  final Duration duration;
  final Curve curve;
  final bool animate;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late Animation<double> _opacity = _c.drive(CurveTween(curve: widget.curve));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.animate && !MediaQuery.disableAnimationsOf(context)) {
      _c.forward(from: 0);
    } else {
      _c.value = 1;
    }
  }

  @override
  void didUpdateWidget(FadeIn old) {
    super.didUpdateWidget(old);
    if (old.curve != widget.curve) {
      _opacity = _c.drive(CurveTween(curve: widget.curve));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
