/// Rolling digits (extracted from the odometer distance, Stage 4 / U1).
///
/// [RollingCell] is one digit wheel at a fractional position; the odometer and
/// [RollingText] both draw with it. Everything moves by transform inside a
/// clip, never by layout, on its own repaint layer.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// The variant flag for [RollingText]. No setting, no UI. Tests default it off
/// (see test/flutter_test_config.dart) so screens read as plain text.
bool kRollingNumbers = true;

/// One digit wheel: shows the digit at [position] (0..9, fractional while
/// moving) clipped to a single line of height [height] and width [width].
class RollingCell extends StatelessWidget {
  const RollingCell({
    super.key,
    required this.position,
    required this.style,
    required this.width,
    required this.height,
  });

  final double position;
  final TextStyle style;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final i = position.floor();
    final frac = position - i;
    Widget at(int d, double dy) => Transform.translate(
      offset: Offset(0, dy),
      child: SizedBox(
        width: width,
        height: height,
        child: Center(child: Text('${d % 10}', softWrap: false, style: style)),
      ),
    );
    return RepaintBoundary(
      child: SizedBox(
        width: width,
        height: height,
        child: ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              at(i, -frac * height),
              if (frac > 0) at(i + 1, (1 - frac) * height),
            ],
          ),
        ),
      ),
    );
  }
}

/// A line of text whose digits roll to their new values.
///
/// At rest it is one plain [Text] (so layout, semantics and tests are exactly
/// the text's), keyed [textKey]. It rolls when [text] changes to a string of
/// the same shape (same length, same non-digits), and once on first show when
/// [fromZero]. A different shape, reduced motion or [kRollingNumbers] off:
/// the text just changes. '\n' starts a new line. Digits move toward their new
/// value (up or down), staggered left to right.
class RollingText extends StatefulWidget {
  const RollingText(
    this.text, {
    super.key,
    required this.style,
    this.textKey,
    this.fromZero = false,
    this.maxLines,
  });

  final String text;
  final TextStyle style;
  final Key? textKey;

  /// As [Text.maxLines]; also bounds the intrinsic height.
  final int? maxLines;

  /// Roll up from 0 the first time it is shown.
  final bool fromZero;

  @override
  State<RollingText> createState() => _RollingTextState();
}

class _RollingTextState extends State<RollingText>
    with SingleTickerProviderStateMixin {
  static const Duration _digit = Duration(milliseconds: 450);
  static const Duration _stagger = MotionDurations.stagger;

  late final AnimationController _c = AnimationController(vsync: this);
  // Per character of the whole string: where the digit started (null: static).
  List<int?> _from = const [];
  bool _rolling = false;
  bool _first = true;

  static bool _isDigit(String ch) =>
      ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;

  bool get _still =>
      !kRollingNumbers || MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) {
        setState(() => _rolling = false);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion (or the flag) turned on while a roll is pending, e.g. in
    // a hidden tab whose ticker is muted: it must not play when shown.
    if (_still && _rolling) _snap();
    if (_first && widget.fromZero) {
      _start([for (final ch in widget.text.split('')) _isDigit(ch) ? 0 : null]);
    }
    _first = false;
  }

  void _start(List<int?> from) {
    if (_still || from.every((f) => f == null)) {
      _snap();
      return;
    }
    _from = from;
    final digits = widget.text.split('').where(_isDigit).length;
    _c.duration = _digit + _stagger * math.max(0, digits - 1);
    _rolling = true;
    _c.forward(from: 0);
  }

  @override
  void didUpdateWidget(RollingText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    final a = old.text, b = widget.text;
    if (a.length != b.length) {
      _snap();
      return;
    }
    final from = <int?>[];
    for (var i = 0; i < b.length; i++) {
      final x = a[i], y = b[i];
      if (_isDigit(y)) {
        if (!_isDigit(x)) {
          _snap();
          return;
        }
        from.add(x == y ? null : int.parse(x));
      } else if (x != y) {
        _snap();
        return;
      } else {
        from.add(null);
      }
    }
    _start(from);
  }

  void _snap() {
    _c.stop();
    _rolling = false;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    if (!_rolling) {
      return Text(
        widget.text,
        key: widget.textKey,
        maxLines: widget.maxLines,
        style: style,
      );
    }
    // Unscaled: Text.rich scales an inline widget by the system text size
    // itself, so the cells inside must not.
    final h = (style.fontSize ?? 14) * (style.height ?? 1.2);
    final cellW = _digitWidth(style);
    final total = _c.duration!.inMilliseconds.toDouble();
    return Semantics(
      label: widget.text.replaceAll('\n', ' '),
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          // One Text.rich, so wrapping and kerning are the settled Text's;
          // only the digits are wheels (inline widgets of one digit's width).
          var digitN = 0;
          final spans = <InlineSpan>[];
          final chars = widget.text.split('');
          // A run of digits and their '.' ':' ',' is one unbreakable inline
          // widget, so a number never splits across lines (the settled Text
          // keeps it whole); every other character stays plain text.
          bool inNumber(String ch) => _isDigit(ch) || '.:,'.contains(ch);
          var i = 0;
          while (i < chars.length) {
            if (!(_isDigit(chars[i]) ||
                (inNumber(chars[i]) &&
                    i + 1 < chars.length &&
                    _isDigit(chars[i + 1]) &&
                    i > 0 &&
                    _isDigit(chars[i - 1])))) {
              spans.add(TextSpan(text: chars[i]));
              i++;
              continue;
            }
            var j = i;
            while (j < chars.length &&
                (_isDigit(chars[j]) ||
                    (inNumber(chars[j]) &&
                        j + 1 < chars.length &&
                        _isDigit(chars[j + 1])))) {
              j++;
            }
            final row = <Widget>[];
            for (var k = i; k < j; k++) {
              final ch = chars[k];
              if (!_isDigit(ch)) {
                row.add(Text(ch, softWrap: false, style: style));
                continue;
              }
              final from = k < _from.length ? _from[k] : null;
              final to = int.parse(ch);
              var pos = to.toDouble();
              if (from != null) {
                final local =
                    ((_c.value * total - digitN * _stagger.inMilliseconds) /
                            _digit.inMilliseconds)
                        .clamp(0.0, 1.0);
                pos =
                    from + (to - from) * MotionCurves.standard.transform(local);
              }
              digitN++;
              row.add(
                RollingCell(
                  position: pos,
                  style: style,
                  width: cellW,
                  height: h,
                ),
              );
            }
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: MediaQuery.withNoTextScaling(
                  child: FittedBox(
                    // A token wider than the line (a huge text scale) shrinks
                    // instead of overflowing.
                    fit: BoxFit.scaleDown,
                    child: Row(mainAxisSize: MainAxisSize.min, children: row),
                  ),
                ),
              ),
            );
            i = j;
          }
          return Text.rich(
            TextSpan(style: style, children: spans),
            maxLines: widget.maxLines,
          );
        },
      ),
    );
  }

  /// The unscaled width of a digit in [style] (tabular: one width fits all).
  static double _digitWidth(TextStyle style) {
    final p = TextPainter(
      text: TextSpan(text: '0', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = p.width;
    p.dispose();
    return w;
  }
}
