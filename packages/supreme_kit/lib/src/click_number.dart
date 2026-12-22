import 'package:flutter/widgets.dart';

import 'one_shot.dart';
import 'tokens.dart';

/// A figure that clicks over whole. When [text] changes, the characters that
/// differ lift a little with the old value complete; then, in one frame, the
/// new value is there complete and drops onto the line, right digit first.
/// No frame shows a cut, faded or mixed value. Settled, it is plain [Text].
class ClickNumber extends StatefulWidget {
  const ClickNumber(
    this.text, {
    super.key,
    required this.style,
    this.semanticLabel,
  });

  final String text;
  final TextStyle style;

  /// Read in place of [text] ("22 kilograms").
  final String? semanticLabel;

  @override
  State<ClickNumber> createState() => _ClickNumberState();
}

class _ClickNumberState extends State<ClickNumber> {
  static const double _lift = 80;
  static const double _drop = 240;
  static const double _gap = 40;

  /// Counts changes, so the same value twice in a row still plays.
  int _change = 0;
  String _from = '';

  @override
  void didUpdateWidget(ClickNumber old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    _from = old.text;
    _change++;
  }

  static bool _differs(String a, String b, int i) => a[i] != b[i];

  @override
  Widget build(BuildContext context) {
    final to = widget.text;
    final n = _from.length > to.length ? _from.length : to.length;
    final before = _from.padLeft(n);
    final after = to.padLeft(n);
    var moving = 0;
    for (var i = 0; i < n; i++) {
      if (_differs(before, after, i)) moving++;
    }
    final last = moving > 1 ? (moving - 1) * _gap : 0.0;
    final total = _lift + _drop + last;
    return Semantics(
      label: widget.semanticLabel ?? to,
      excludeSemantics: true,
      child: OneShot(
        total: Duration(milliseconds: total.toInt()),
        trigger: _change == 0 ? null : _change,
        builder: (context, ms) => AnimatedBuilder(
          animation: ms,
          builder: (context, _) {
            final t = ms.value;
            if (t >= total || moving == 0) return _word(to);
            return t < _lift
                ? _row(before, after, (_) {
                    return -0.12 * phase(t, 0, _lift, SupremeMotion.exit);
                  })
                : _row(after, before, (order) {
                    return 0.16 * (1 - phase(t, _lift + _gap * order, _drop));
                  });
          },
        ),
      ),
    );
  }

  Widget _word(String s) => Text(s, style: widget.style, softWrap: false);

  /// [shown] whole, each character that differs from [other] moved by
  /// `shift(order)` of its height; order 0 is the rightmost.
  Widget _row(String shown, String other, double Function(int order) shift) {
    final children = <Widget>[];
    var order = 0;
    var still = '';
    void flush() {
      if (still.trim().isNotEmpty) children.add(_word(still.trimLeft()));
      still = '';
    }

    for (var i = shown.length - 1; i >= 0; i--) {
      if (!_differs(shown, other, i)) {
        still = shown[i] + still;
        continue;
      }
      flush();
      final dy = shift(order++);
      if (shown[i] == ' ') continue;
      children.add(
        FractionalTranslation(
          translation: Offset(0, dy),
          child: _word(shown[i]),
        ),
      );
    }
    flush();
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      textDirection: TextDirection.ltr,
      children: children.reversed.toList(),
    );
  }
}
