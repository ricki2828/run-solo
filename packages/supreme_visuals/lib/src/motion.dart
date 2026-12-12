/// The calm micro-motion kit (Neon's motion review, #1 and #2): one set of
/// timings and four small widgets every Supreme app moves with. Everyday
/// motion settles in 220 ms on a near-critically-damped spring; an entrance
/// takes 600-800 ms on [entranceCurve]. Nothing here loops: each move plays
/// once, then its ticker is gone (an idle screen schedules no frames).
/// Reduced motion (the system's or the app's setting) shows the final state.
/// No assets: pure Flutter.
library;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'look.dart';
import 'play.dart';

/// The variant flag, like the app's other test-default switches: false shows
/// every motion in this file at its final state at once, as reduced motion
/// does. A host's test config turns it off so goldens that pin a still
/// frame keep showing the real figures; a test of the motion turns it on.
bool kMotionKitPlays = true;

/// True where this kit's motion should not play: the system's or the app's
/// reduced-motion setting, or [kMotionKitPlays] off.
bool motionStill(BuildContext context) =>
    !kMotionKitPlays || MediaQuery.disableAnimationsOf(context);

/// Everyday motion: a pill sliding, a dot widening, a panel opening.
const Duration settleDuration = Duration(milliseconds: 220);

/// An entrance: a figure counting up, bars rising (600-800 ms).
const Duration entranceDuration = Duration(milliseconds: 700);

/// The entrance curve, `cubic(0.16, 1, 0.3, 1)`: fast out, long settle. It
/// never goes backwards, which an odometer relies on.
const Curve entranceCurve = momentCurve;

/// The settle curve for implicit animations (dots, panels): ends without
/// overshoot, close to the spring's own shape.
const Curve settleCurve = Curves.easeOutCubic;

/// Near critically damped (ratio 0.9): about 220 ms to rest, a hair of
/// overshoot at most.
final SpringDescription settleSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 400,
  ratio: 0.9,
);

/// Where each character of [text] sits on its wheel at progress [t]: a
/// digit's wheel runs from 0 up to the digit itself (0.0 to 9.0, forwards
/// only: never past it, never back), every other character is null (it does
/// not turn). The leftmost digit starts first and the last digit last, all
/// landing together at t = 1, so the real figure is the only place the
/// wheels ever stop.
List<double?> odometerPositions(String text, double t) {
  final digits = [
    for (var i = 0; i < text.length; i++)
      if (_isDigit(text.codeUnitAt(i))) i,
  ];
  return [
    for (var i = 0; i < text.length; i++)
      if (!_isDigit(text.codeUnitAt(i)))
        null
      else
        _wheelAt(
          text.codeUnitAt(i) - 0x30,
          digits.indexOf(i),
          digits.length,
          t,
        ),
  ];
}

/// Digit [d], the [k]th of [n] digits, at progress [t].
double _wheelAt(int d, int k, int n, double t) =>
    d * entranceCurve.transform(seg(t, 0.25 * k / n, 1));

bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

/// A figure whose digits roll up from 0 to the real value ONCE, when first
/// seen, then lock: from then on it is plain [Text] in the same style (so a
/// reader, a test or a golden finds the words as they are), and a changed
/// [text] shows at once without rolling. It never counts down, whatever the
/// screen does round it (scrolling away, a hidden tab, a data refresh).
/// Each digit's wheel is as wide as the digit it lands on (give [style]
/// tabular figures to keep columns fixed); commas, colons and units do not
/// turn.
class Odometer extends StatefulWidget {
  const Odometer(
    this.text, {
    super.key,
    required this.style,
    this.play = true,
    this.duration = entranceDuration,
    this.semanticLabel,
  });

  /// The figure as it should finally read ("8,420", "5:42 /km").
  final String text;
  final TextStyle style;

  /// False waits (a page not showing): the roll starts the first time it is
  /// true and the screen can be seen.
  final bool play;
  final Duration duration;

  /// Read out in place of the digits while they turn.
  final String? semanticLabel;

  @override
  State<Odometer> createState() => _OdometerState();
}

class _OdometerState extends State<Odometer>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;
  bool _started = false;
  bool _locked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeStart();
  }

  @override
  void didUpdateWidget(Odometer old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      // A new figure arrives as it is: no roll, and above all no roll down.
      _started = true;
      _lock();
    }
    _maybeStart();
  }

  void _lock() {
    _locked = true;
    _c?.stop();
  }

  void _maybeStart() {
    if (_started || !widget.play) return;
    // Hidden (a route on top, an offstage tab): wait to be seen.
    if (!TickerMode.valuesOf(context).enabled) return;
    _started = true;
    if (motionStill(context)) {
      _locked = true;
      return;
    }
    _c = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _locked = true);
        }
      })
      ..forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  TextStyle get _style => widget.style;

  // Wheel metrics, measured once per style and text scale (not per frame).
  TextStyle? _mStyle;
  TextScaler? _mScaler;
  double _wheelW = 0, _wheelH = 0;

  void _measure(TextStyle style, TextScaler scaler) {
    if (style == _mStyle && scaler == _mScaler) return;
    _mStyle = style;
    _mScaler = scaler;
    var w = 0.0;
    for (var d = 0; d < 10; d++) {
      final probe = paintText('$d', style, scaler);
      if (probe.width > w) w = probe.width;
      _wheelH = probe.height;
      probe.dispose();
    }
    // As wide as the widest digit, so no digit is clipped as it passes;
    // with tabular figures all ten are the same width.
    _wheelW = w;
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (_locked || c == null || motionStill(context)) {
      // Before the roll starts (waiting to be seen) the real figure shows:
      // never a blank, never a zero.
      return Text(widget.text, style: _style, softWrap: false);
    }
    final style = _style;
    _measure(style, MediaQuery.textScalerOf(context));
    final text = widget.text;
    final n = text.codeUnits.where(_isDigit).length;
    final parts = <Widget>[];
    var run = StringBuffer();
    void flush() {
      if (run.isEmpty) return;
      parts.add(Text(run.toString(), style: style, softWrap: false));
      run = StringBuffer();
    }

    var k = 0;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (!_isDigit(unit)) {
        run.write(text[i]);
        continue;
      }
      flush();
      parts.add(
        _Wheel(
          key: ValueKey('odometer-wheel-$i'),
          animation: c,
          digit: unit - 0x30,
          index: k++,
          of: n,
          width: _wheelW,
          height: _wheelH,
          style: style,
        ),
      );
    }
    flush();
    return Semantics(
      label: widget.semanticLabel ?? text,
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: parts),
    );
  }
}

/// One wheel: its strip of ten digits is built once; each frame only moves it.
class _Wheel extends StatelessWidget {
  const _Wheel({
    super.key,
    required this.animation,
    required this.digit,
    required this.index,
    required this.of,
    required this.width,
    required this.height,
    required this.style,
  });

  final Animation<double> animation;
  final int digit, index, of;
  final double width, height;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: 0,
        maxHeight: height * 10,
        child: AnimatedBuilder(
          animation: animation,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var d = 0; d < 10; d++)
                SizedBox(
                  height: height,
                  child: Center(
                    child: Text('$d', style: style, softWrap: false),
                  ),
                ),
            ],
          ),
          builder: (context, strip) => Transform.translate(
            offset: Offset(
              0,
              -_wheelAt(digit, index, of, animation.value) * height,
            ),
            child: strip,
          ),
        ),
      ),
    ),
  );
}

/// Builds with `seen` false until the widget has been in view once, then
/// true for good: for a move that should play when the runner gets to it, not
/// at launch (a card below the fold in a scroll view; a ticker mode does not
/// know about scrolling). With no scroll view round it, it is seen at once.
/// Checked after layout, after each scroll update and when the window
/// changes size; once seen it listens to nothing.
///
/// Limits: only the nearest [Scrollable] is looked at (a card in a nested
/// scroller inside a scrolled page counts as seen when it is in the inner
/// one's view), and a page held offstage (an `IndexedStack`) counts as seen
/// when its box is on screen. It keeps no memory past its own State: a lazy
/// list that drops the widget when it scrolls far off would play it again on
/// return, so such a list must keep it alive if the move is to play once
/// (Progress's list builds 10000 px either side, so it never drops it).
class FirstVisible extends StatefulWidget {
  const FirstVisible({super.key, required this.builder});

  final Widget Function(BuildContext context, bool seen) builder;

  @override
  State<FirstVisible> createState() => _FirstVisibleState();
}

class _FirstVisibleState extends State<FirstVisible>
    with WidgetsBindingObserver {
  ScrollPosition? _position;
  bool _seen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// A resize (rotation, split screen, the test view) can bring it into view
  /// without a scroll.
  @override
  void didChangeMetrics() {
    if (!_seen) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seen) return;
    final next = Scrollable.maybeOf(context)?.position;
    if (next != _position) {
      _position?.removeListener(_onScroll);
      _position = next;
      next?.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _position?.removeListener(_onScroll);
    super.dispose();
  }

  /// The scroll position changes before the frame lays out: read where the
  /// card is after it has.
  void _onScroll() {
    if (!_seen) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (_seen || !mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final scroll = Scrollable.maybeOf(context);
    final view = scroll?.context.findRenderObject();
    var visible = scroll == null;
    if (!visible && view is RenderBox && view.hasSize) {
      final mine = box.localToGlobal(Offset.zero) & box.size;
      final port = view.localToGlobal(Offset.zero) & view.size;
      final shown = mine.intersect(port);
      // Some of it, not a sliver: a quarter of its height, at most 40 px.
      visible =
          shown.width > 0 &&
          shown.height >= (mine.height * 0.25).clamp(1.0, 40.0);
    }
    if (!visible) return;
    _position?.removeListener(_onScroll);
    _position = null;
    WidgetsBinding.instance.removeObserver(this);
    setState(() => _seen = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_seen) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    return widget.builder(context, _seen);
  }
}

/// A pill behind a row of [count] equal segments that slides to segment
/// [index] on [settleSpring] when it changes, and rests there (no ticker
/// once it has). Reduced motion moves it at once. The segments themselves
/// ([child], a Row of equal Expanded labels) are the host's.
class SlidingPill extends StatefulWidget {
  const SlidingPill({
    super.key,
    required this.index,
    required this.count,
    required this.color,
    required this.child,
    this.radius = const BorderRadius.all(Radius.circular(999)),
  });

  final int index;
  final int count;
  final Color color;
  final BorderRadius radius;
  final Widget child;

  @override
  State<SlidingPill> createState() => _SlidingPillState();
}

class _SlidingPillState extends State<SlidingPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  @override
  void didUpdateWidget(SlidingPill old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    if (motionStill(context)) {
      _c.value = widget.index.toDouble();
      return;
    }
    _c.animateWith(
      SpringSimulation(
        settleSpring,
        _c.value,
        widget.index.toDouble(),
        _c.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.count < 1 ? 1 : widget.count;
    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) => Align(
              alignment: Alignment(n < 2 ? 0 : -1 + 2 * _c.value / (n - 1), 0),
              child: FractionallySizedBox(
                widthFactor: 1 / n,
                heightFactor: 1,
                child: DecoratedBox(
                  key: const ValueKey('sliding-pill'),
                  decoration: BoxDecoration(
                    color: widget.color,
                    borderRadius: widget.radius,
                  ),
                ),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

/// A panel that opens and closes in [settleDuration]: the height eases and
/// nothing overshoots; closed, it is not built, so it is not read out.
/// Reduced motion cuts at once.
class SettleExpand extends StatelessWidget {
  const SettleExpand({super.key, required this.open, required this.child});

  final bool open;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = motionStill(context) ? Duration.zero : settleDuration;
    return ClipRect(
      child: AnimatedSize(
        duration: d,
        curve: settleCurve,
        alignment: Alignment.topCenter,
        child: open ? child : const SizedBox(width: double.infinity, height: 0),
      ),
    );
  }
}

/// A pager's dots: the showing page's dot is a wide pill, and it widens and
/// narrows in [settleDuration] as the page turns. Same size and spacing as
/// a static row of dots.
class SettleDots extends StatelessWidget {
  const SettleDots({
    super.key,
    required this.count,
    required this.index,
    required this.active,
    required this.idle,
    this.dot = 6,
    this.activeWidth = 18,
    this.gap = 6,
  });

  final int count;
  final int index;
  final Color active;
  final Color idle;
  final double dot;
  final double activeWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final d = motionStill(context) ? Duration.zero : settleDuration;
    return Row(
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            key: ValueKey('settle-dot-$i'),
            duration: d,
            curve: settleCurve,
            width: i == index ? activeWidth : dot,
            height: dot,
            margin: EdgeInsets.only(right: gap),
            decoration: BoxDecoration(
              color: i == index ? active : idle,
              borderRadius: BorderRadius.circular(dot / 2),
            ),
          ),
      ],
    );
  }
}

/// How far bar [i] of [n] has risen at progress [t]: a short wave left to
/// right, each bar easing out and landing exactly at 1 (no overshoot: a bar
/// is a figure).
double barRise(double t, int i, int n) {
  if (n <= 0) return 1;
  final start = i / n * 0.4;
  return outCubic(seg(t, start, start + 0.6));
}
