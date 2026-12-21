import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// Digits, an optional decimal part, and nothing else numeric around them:
/// "6.00 km", "VO2 38.3", "MID 85". Sessions ("8 × 400 m"), times ("23:03")
/// and "4x4" do not match.
final RegExp _single = RegExp(r'^([^0-9]*(?:VO2 )?)(\d+(?:\.\d+)?)([^0-9:]*)$');

/// A figure that counts up from zero the first time it is shown (spec v2.1
/// section 10). Any other text, and reduced motion, is shown as given.
class CountUpText extends StatefulWidget {
  const CountUpText(
    this.text, {
    super.key,
    this.textKey,
    this.style,
    this.play = true,
  });

  /// False while the figure is hidden (a page not showing yet): the count
  /// waits for the first time it can be seen, and never runs again.
  final bool play;
  final String text;
  final Key? textKey;
  final TextStyle? style;

  @override
  State<CountUpText> createState() => _CountUpTextState();
}

class _CountUpTextState extends State<CountUpText> {
  bool _started = false;

  @override
  Widget build(BuildContext context) {
    final CountUpText(:text, :textKey, :style) = widget;
    _started = _started || widget.play;
    final m = _single.firstMatch(text);
    if (!_started || m == null || MediaQuery.disableAnimationsOf(context)) {
      return Text(text, key: textKey, style: style);
    }
    final figure = m[2]!;
    final decimals = figure.contains('.') ? figure.split('.')[1].length : 0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: double.parse(figure)),
      duration: const Duration(milliseconds: 900),
      curve: MotionCurves.emphasized,
      builder: (context, v, _) => Text(
        v == double.parse(figure)
            ? text
            : '${m[1]}${v.toStringAsFixed(decimals)}${m[3]}',
        key: textKey,
        style: style,
        semanticsLabel: text,
      ),
    );
  }
}
