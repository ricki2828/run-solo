/// Progress primitives every visual is drawn from: a painter takes a
/// progress `t` from 0 to 1, so a golden can pin any frame, and [PlayOnce]
/// supplies it on a phone. Moved here from Run's home motion kit so the
/// three apps share one clock.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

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

/// The "moment" ease: fast out, long settle (`Cubic(0.16, 1, 0.3, 1)`).
const Curve momentCurve = Cubic(0.16, 1, 0.3, 1);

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
  /// Made only when there is a move to play: never under reduced motion,
  /// and never just to be disposed.
  AnimationController? _c;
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
    if (MediaQuery.disableAnimationsOf(context)) return;
    _c = AnimationController(vsync: this, duration: widget.duration)..forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.builder(context, 1);
    }
    if (c == null) return widget.builder(context, _started ? 1 : 0);
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) => widget.builder(context, c.value),
    );
  }
}

/// How a visual arrives. Calm screens (Home, Today, History, Progress) use
/// [calm]: 200-250 ms, everything together. Finishes, bests and milestones
/// use [moment]: 600-800 ms, in sequence. Reduced motion shows the final
/// frame either way.
enum VisualBeat { calm, moment }

/// The calm arrival, shared by every visual.
const Duration calmDuration = Duration(milliseconds: 220);

/// Plays [builder] once over [calm] or [moment] by [beat]; a fixed [t] pins
/// one frame (goldens) and never ticks.
class VisualClock extends StatelessWidget {
  const VisualClock({
    super.key,
    required this.beat,
    required this.moment,
    required this.play,
    required this.t,
    required this.builder,
  });

  final VisualBeat beat;

  /// This visual's moment length (the motion spec's per-component figure).
  final Duration moment;
  final bool play;
  final double? t;
  final Widget Function(BuildContext context, double t) builder;

  @override
  Widget build(BuildContext context) {
    final fixed = t;
    if (fixed != null) return builder(context, fixed.clamp(0.0, 1.0));
    return PlayOnce(
      play: play,
      duration: beat == VisualBeat.calm ? calmDuration : moment,
      builder: builder,
    );
  }
}

/// Words painted onto a canvas (a lane label on the rail, the YOU tag, the
/// usual line's key, a belt marker), read out when the visual has no label
/// of its own: a canvas says nothing by itself. Under a visual's label
/// they are not read again ([visualSemantics] excludes them).
Widget paintedWords(List<String> words, Widget child) => words.isEmpty
    ? child
    : Semantics(container: true, label: words.join(', '), child: child);

/// A painted visual's semantics. With the host's one-line [label], that is
/// the whole reading (the figures and words inside are not read again, so
/// the label must say them). Without one, the words and figures inside are
/// read as they are; the painting itself says nothing either way.
Widget visualSemantics(String? label, Widget child) => label == null
    ? child
    : Semantics(
        container: true,
        image: true,
        label: label,
        child: ExcludeSemantics(child: child),
      );
