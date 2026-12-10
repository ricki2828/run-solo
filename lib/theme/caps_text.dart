import 'package:flutter/material.dart';

/// Barlow Condensed cap height (OS/2 sCapHeight 700 / 1000 upm).
const double kDisplayCapEm = 0.7;

/// How far (px, positive = low) the caps' vertical middle sits below the
/// middle of the line box for a display [style]. Measured with the engine's own
/// metrics, so it holds on whatever the platform reports. A face's ascent and
/// descent need not balance its caps, so a plain `Text` in a button can park
/// them off centre ("Start not in middle of button", Ricki 14-Oct).
double displayCapsOffset(TextStyle style, {String text = 'H'}) {
  final size = style.fontSize ?? 14;
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final baseline = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  final offset = baseline - kDisplayCapEm * size / 2 - tp.height / 2;
  tp.dispose();
  return offset;
}

/// A display label with its caps optically centred in the box it is
/// laid out in. Use for every big display-type button label so the fix lives
/// in one place. Inside a button the style comes from the button's textStyle.
class CapsText extends StatelessWidget {
  const CapsText(this.data, {super.key, this.style, this.maxLines = 1});

  final String data;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final resolved = DefaultTextStyle.of(context).style.merge(style);
    final dy = displayCapsOffset(resolved);
    return Transform.translate(
      offset: Offset(0, -dy),
      child: Text(data, style: style, maxLines: maxLines, softWrap: false),
    );
  }
}
