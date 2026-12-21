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
  });

  final String text;
  final TextStyle style;
  final Key? textKey;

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

  static bool _isDigit(String ch) =>
      ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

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
    if (_first && widget.fromZero) {
      _start([for (final ch in widget.text.split('')) _isDigit(ch) ? 0 : null]);
    }
    _first = false;
  }

  bool _first = true;

  void _start(List<int?> from) {
    if (!kRollingNumbers || _reduced || from.every((f) => f == null)) return;
    _from = from;
    final digits = widget.text.split('').where(_isDigit).length;
    final total = _digit + _stagger * math.max(0, digits - 1);
    _c.duration = total;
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
    if (!_rolling) _snap();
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
    if (!_rolling) return Text(widget.text, key: widget.textKey, style: style);
    final size = style.fontSize ?? 14;
    final h = size * (style.height ?? 1.2);
    final cellW = _digitWidth(style);
    final lines = widget.text.split('\n');
    final totalMs = _c.duration!.inMilliseconds.toDouble();
    return Semantics(
      label: widget.text.replaceAll('\n', ' '),
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          var idx = 0; // character index in the whole string
          var digitN = 0;
          final column = <Widget>[];
          for (final line in lines) {
            final row = <Widget>[];
            for (final ch in line.split('')) {
              final from = idx < _from.length ? _from[idx] : null;
              idx++;
              if (!_isDigit(ch)) {
                row.add(Text(ch, softWrap: false, style: style));
                continue;
              }
              final to = int.parse(ch);
              double pos = to.toDouble();
              if (from != null) {
                final local =
                    ((_c.value * totalMs - digitN * _stagger.inMilliseconds) /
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
            idx++; // the '\n'
            column.add(Row(mainAxisSize: MainAxisSize.min, children: row));
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: column,
          );
        },
      ),
    );
  }

  /// The width of a digit in [style] (tabular, so one width fits all).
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
