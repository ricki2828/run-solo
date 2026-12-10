import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../map/map_surface.dart';
import '../map/route_builder.dart';
import '../theme/motion.dart';

/// The one-time reveal on a run that has just finished: the route draws
/// itself, the figures count up, and the zone bars fill when they are first
/// on screen. A tap anywhere (not a scroll) skips to the final state; with
/// [still] (reduced motion) it starts there. Nothing above it in the tree
/// means nothing animates, so history views are untouched.
class AfterRunReveal extends StatefulWidget {
  const AfterRunReveal({super.key, required this.still, required this.child});
  final bool still;
  final Widget child;

  static AfterRunRevealState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RevealScope>()?.state;

  @override
  State<AfterRunReveal> createState() => AfterRunRevealState();
}

class AfterRunRevealState extends State<AfterRunReveal>
    with TickerProviderStateMixin {
  static const int drawMs = 1100;
  static const int totalMs = 1340;

  /// [CountUpText]'s own run.
  static const int countMs = 900;

  late final AnimationController main = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: totalMs),
  );
  late final AnimationController _zones = AnimationController(
    vsync: this,
    duration: MotionDurations.base,
  );
  late final Animation<double> zones = CurvedAnimation(
    parent: _zones,
    curve: MotionCurves.standard,
  );

  /// True once the runner has tapped past the reveal.
  final ValueNotifier<bool> skipped = ValueNotifier(false);

  bool get counting => main.value * totalMs < countMs;

  bool _started = false;
  Offset? _down;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.still) {
      main.value = 1;
      _zones.value = 1;
    } else if (!_started) {
      main.forward();
    }
    _started = true;
  }

  void seeZones() {
    if (_zones.value == 0 && !_zones.isAnimating) _zones.forward();
  }

  void skip() {
    // Only a tap during the reveal rests the chips: a best that lands after
    // it still flashes.
    if (main.value < 1) skipped.value = true;
    main.value = 1;
    _zones.value = 1;
  }

  @override
  void dispose() {
    main.dispose();
    _zones.dispose();
    skipped.dispose();
    super.dispose();
  }

  // A raw listener: it never takes the tap from Done, a chip or the map.
  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) => _down = e.position,
    onPointerUp: (e) {
      final down = _down;
      if (down != null && (e.position - down).distance <= kTouchSlop) skip();
    },
    child: _RevealScope(state: this, child: widget.child),
  );
}

class _RevealScope extends InheritedWidget {
  const _RevealScope({required this.state, required super.child});
  final AfterRunRevealState state;

  @override
  bool updateShouldNotify(_RevealScope old) => false;
}

/// The route drawing itself over the map card, then fading to the map. It
/// takes the taps meant for the map while it is up, so the first tap only
/// skips.
class AfterRunRouteDraw extends StatelessWidget {
  const AfterRunRouteDraw({
    super.key,
    required this.reveal,
    required this.route,
    this.plan,
    this.color,
  });
  final AfterRunRevealState reveal;
  final RouteGeometry route;
  final List<GeoPoint>? plan;
  final Color? color;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: reveal.main,
    builder: (context, _) {
      if (reveal.main.value >= 1) return const SizedBox.shrink();
      const draw = AfterRunRevealState.drawMs;
      final ms = reveal.main.value * AfterRunRevealState.totalMs;
      final fade = ((ms - draw) / (AfterRunRevealState.totalMs - draw)).clamp(
        0.0,
        1.0,
      );
      return GestureDetector(
        key: const ValueKey('after-run-route'),
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ExcludeSemantics(
          child: Opacity(
            opacity: 1 - fade,
            child: RouteShape(
              route: route,
              plan: plan,
              color: color,
              drawn: Curves.easeInOut.transform((ms / draw).clamp(0.0, 1.0)),
            ),
          ),
        ),
      );
    },
  );
}

/// Calls [onSeen] once [child] has scrolled into its list's viewport.
class WhenSeen extends StatefulWidget {
  const WhenSeen({super.key, required this.onSeen, required this.child});
  final VoidCallback onSeen;
  final Widget child;

  @override
  State<WhenSeen> createState() => _WhenSeenState();
}

class _WhenSeenState extends State<WhenSeen> {
  /// How much of the child must show.
  static const double _peek = 48;

  ScrollPosition? _position;
  bool _seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _position?.removeListener(_check);
    _position = Scrollable.maybeOf(context)?.position;
    if (!_seen) _position?.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (_seen || !mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    final view = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box == null || !box.attached || view is! RenderBox) return;
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    if (top > view.size.height - _peek) return;
    _seen = true;
    _position?.removeListener(_check);
    widget.onSeen();
  }

  @override
  void dispose() {
    _position?.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
