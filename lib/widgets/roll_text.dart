import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// A live number that rolls when it changes: the old value slides out and
/// fades, the new one slides in from the side the number moved (up for more,
/// down for less). Short (200 ms) and small (a third of the font size, never
/// a tumble), no overshoot, no blur.
///
/// Nothing rolls on first show or with reduce motion. A number that updates
/// every second (heart rate) must not stack animations, so a change that
/// lands while a roll is playing, or sooner than [minGap] after the last roll
/// began, just updates the number.
class RollText extends StatefulWidget {
  const RollText(
    this.text, {
    super.key,
    this.textKey,
    required this.style,
    this.minGap = const Duration(milliseconds: 1500),
  });
  final String text;
  final Key? textKey;
  final TextStyle style;

  /// The least time between the starts of two rolls.
  final Duration minGap;

  /// The slide, as a share of the font size.
  static const double shift = 0.33;

  /// +1 when [to] reads as more than [from], else -1 (text that is not a
  /// number, like "--", counts as more).
  static int directionOf(String from, String to) {
    final a = double.tryParse(from);
    final b = double.tryParse(to);
    if (a == null || b == null) return 1;
    return b >= a ? 1 : -1;
  }

  /// How far through the roll the slide is at [t] (0..1), easing out.
  static double eased(double t) =>
      Curves.easeOutCubic.transform(t.clamp(0.0, 1.0));

  @override
  State<RollText> createState() => _RollTextState();
}

class _RollTextState extends State<RollText>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  String? _old;
  int _dir = 1;
  Duration? _lastRoll;

  @override
  void didUpdateWidget(RollText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    final tooSoon = _lastRoll != null && now - _lastRoll! < widget.minGap;
    // A change while a roll plays just updates the number under it.
    if (_c.isAnimating) return;
    if (tooSoon || MediaQuery.disableAnimationsOf(context)) {
      _c.value = 0;
      _old = null;
      return;
    }
    _lastRoll = now;
    _old = old.text;
    _dir = RollText.directionOf(old.text, widget.text);
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shift = (widget.style.fontSize ?? 40) * RollText.shift;
    return ClipRect(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final e = RollText.eased(_c.value);
          final rolling = _old != null && _c.isAnimating;
          return Stack(
            children: [
              Transform.translate(
                key: const Key('roll.new'),
                offset: Offset(0, rolling ? _dir * shift * (1 - e) : 0),
                child: Opacity(
                  opacity: rolling ? e : 1,
                  alwaysIncludeSemantics: true,
                  child: Text(
                    widget.text,
                    key: widget.textKey,
                    softWrap: false,
                    style: widget.style,
                  ),
                ),
              ),
              if (rolling)
                Positioned.fill(
                  child: Opacity(
                    opacity: 1 - e,
                    child: Transform.translate(
                      offset: Offset(0, -_dir * shift * e),
                      // Painted, not a Text: it is on its way out and must
                      // not count as a second copy of the old number.
                      child: CustomPaint(
                        painter: _OldNumber(
                          _old!,
                          DefaultTextStyle.of(context).style
                              .merge(widget.style),
                          Directionality.of(context),
                          MediaQuery.textScalerOf(context),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _OldNumber extends CustomPainter {
  _OldNumber(this.text, this.style, this.dir, this.scaler);
  final String text;
  final TextStyle style;
  final TextDirection dir;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: dir,
        textScaler: scaler,
      )
      ..layout()
      ..paint(canvas, Offset.zero);
  }

  @override
  bool shouldRepaint(_OldNumber old) =>
      old.text != text || old.style != style || old.scaler != scaler;
}
