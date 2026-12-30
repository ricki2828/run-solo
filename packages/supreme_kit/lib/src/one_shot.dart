import 'package:flutter/widgets.dart';

import 'tokens.dart';

/// Runs a clock of [total] ONCE and hands it to [builder] as milliseconds;
/// at rest it reads [total], so a piece at rest shows its settled frame.
///
/// It plays when first built ([onMount]) and each time [trigger] changes to
/// something that is not null; a null trigger settles at once. Reduced motion
/// goes straight to the end. Nothing repeats.
class OneShot extends StatefulWidget {
  const OneShot({
    super.key,
    required this.total,
    required this.builder,
    this.trigger,
    this.onMount = false,
    this.cue,
    this.onCue,
  });

  final Duration total;
  final Object? trigger;
  final bool onMount;

  /// Calls [onCue] once each run when the clock passes [cue] (a haptic on
  /// the beat). It may run while widgets build: it must not set state.
  final Duration? cue;
  final VoidCallback? onCue;

  final Widget Function(BuildContext context, Animation<double> ms) builder;

  @override
  State<OneShot> createState() => _OneShotState();
}

class _OneShotState extends State<OneShot> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late Animation<double> _ms;
  late bool _waiting;
  bool _cued = true;

  @override
  void initState() {
    super.initState();
    _waiting = widget.onMount;
    _c = AnimationController(
      vsync: this,
      duration: widget.total,
      value: _waiting ? 0 : 1,
    )..addListener(_onTick);
    _ms = _clock();
  }

  Animation<double> _clock() => _c.drive(
    Tween<double>(begin: 0, end: widget.total.inMilliseconds.toDouble()),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startIfWaiting();
    if (_c.isAnimating && MediaQuery.disableAnimationsOf(context)) _settle();
  }

  @override
  void didUpdateWidget(OneShot old) {
    super.didUpdateWidget(old);
    if (old.total != widget.total) {
      _c.duration = widget.total;
      _ms = _clock();
    }
    if (old.trigger != widget.trigger) {
      if (widget.trigger == null) {
        _waiting = false;
        _cued = true;
        _settle();
      } else {
        _start();
      }
    }
  }

  void _startIfWaiting() {
    if (!_waiting) return;
    // A hidden tab: wait to be seen.
    if (!TickerMode.valuesOf(context).enabled) return;
    _start();
  }

  void _start() {
    _waiting = false;
    _cued = false;
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _settle();
    } else {
      _c.forward(from: 0);
    }
  }

  void _settle() => _c.value = 1;

  void _onTick() {
    final cue = widget.cue;
    if (_cued || cue == null || _ms.value < cue.inMilliseconds) return;
    _cued = true;
    widget.onCue?.call();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _ms);
}

/// Words that run the last few pixels to their mark as a new state appears.
/// They are whole from the first frame.
class RunIn extends StatelessWidget {
  const RunIn({
    super.key,
    required this.child,
    this.delay = 0,
    this.play = true,
  });

  final Widget child;

  /// Milliseconds.
  final int delay;

  /// False when it was already there: it is at its mark from the start.
  final bool play;

  static const double _length = 320;
  static const double _from = -14;

  @override
  Widget build(BuildContext context) => OneShot(
    total: Duration(milliseconds: delay + _length.toInt()),
    onMount: play,
    builder: (context, ms) => AnimatedBuilder(
      animation: ms,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(_from * (1 - phase(ms.value, delay * 1.0, _length)), 0),
        child: child,
      ),
    ),
  );
}
