import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// Bar heights for [values] in a plot [height] tall, scaled so the tallest
/// of the values and [usual] fills it. A value above zero is never shorter
/// than [minBar] (a short day still shows); zero stays zero. All zero, or
/// nothing, gives all zeros (the ghost rails). NaN or infinity counts as
/// nothing, and a usual that is not a number is no usual.
List<double> columnHeights(
  List<double> values,
  double height, {
  double? usual,
  double minBar = 3,
}) {
  final top = _top(values, usual);
  if (top <= 0 || height <= 0 || !height.isFinite) {
    return List.filled(values.length, 0);
  }
  return [
    for (final v in values)
      !v.isFinite || v <= 0
          ? 0
          : math.max(minBar, math.min(height, v / top * height)),
  ];
}

/// The usual line's height from the bottom, on the same scale; null with no
/// usual (or one that is not a number).
double? usualLineHeight(List<double> values, double height, double? usual) {
  if (usual == null || !usual.isFinite || usual <= 0) return null;
  return usual / _top(values, usual) * height;
}

double _top(List<double> values, double? usual) =>
    [...values, ?usual].where((v) => v.isFinite).fold(0.0, math.max);

/// 1. Usual-line columns: 5 to 7 bars against a dashed line at the runner's
/// own usual, the active bar outlined in ink. Calm: all rise together.
/// Moment: one after another with a little overshoot (680 ms). Sparse (all
/// zero): ghost rails; no usual: no line.
class UsualLineColumns extends StatelessWidget {
  const UsualLineColumns({
    super.key,
    required this.values,
    this.usual,
    this.usualLabel,
    this.highlight,
    this.colors,
    this.labels,
    this.height = 64,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  });

  final List<double> values;

  /// The runner's usual on the same scale as [values]; null draws no line.
  final double? usual;

  /// Over the line's left end ("USUAL 3.7"); the host words it.
  final String? usualLabel;

  /// The bar outlined in ink (today, this week).
  final int? highlight;

  /// One per bar (a run type, a lane); null bars are drawn quiet, the
  /// highlighted one in the accent.
  final List<Color?>? colors;

  /// Under each bar ("M", "T"); none when null.
  final List<String>? labels;
  final double height;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 680);

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final names = labels;
    return visualSemantics(
      semanticLabel,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          paintedWords(
            [
              if (usualLabel != null &&
                  usual != null &&
                  usual!.isFinite &&
                  usual! > 0)
                usualLabel!,
            ],
            SizedBox(
              height: height,
              child: VisualClock(
                beat: beat,
                moment: moment,
                play: play,
                t: t,
                builder: (context, t) => CustomPaint(
                  painter: _ColumnsPainter(
                    values: values,
                    usual: usual,
                    usualLabel: usualLabel,
                    highlight: highlight,
                    colors: colors,
                    look: l,
                    scaler: scaler,
                    beat: beat,
                    t: t,
                  ),
                ),
              ),
            ),
          ),
          if (names != null && names.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                for (final (i, n) in names.indexed) ...[
                  if (i > 0) const SizedBox(width: _ColumnsPainter.gap),
                  Expanded(
                    child: Text(
                      n,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: l.label.copyWith(
                        color: i == highlight ? l.ink : l.inkMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ColumnsPainter extends CustomPainter {
  _ColumnsPainter({
    required this.values,
    required this.usual,
    required this.usualLabel,
    required this.highlight,
    required this.colors,
    required this.look,
    required this.scaler,
    required this.beat,
    required this.t,
  });

  final List<double> values;
  final double? usual;
  final String? usualLabel;
  final int? highlight;
  final List<Color?>? colors;
  final VisualLook look;
  final TextScaler scaler;
  final VisualBeat beat;
  final double t;

  static const double gap = 6;
  static const double _stub = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    final label = usualLabel == null || usual == null
        ? null
        : paintText(usualLabel!, look.label, scaler);
    // The line's key sits over the bars ("- - USUAL 305"), never on them.
    final head = label == null ? 2.0 : label.height + 6;
    final plot = math.max(0.0, size.height - head);
    final hs = columnHeights(values, plot, usual: usual);
    final w = (size.width - gap * (n - 1)) / n;
    final r = Radius.circular(math.min(6, w / 4));
    final stagger = n < 2 ? 0.0 : 0.45 / (n - 1);
    for (var i = 0; i < n; i++) {
      final x = i * (w + gap);
      final p = beat == VisualBeat.calm
          ? outCubic(t)
          : outBack(seg(t, i * stagger, i * stagger + 0.55));
      final h = hs[i] * p;
      final lit = i == highlight;
      if (hs[i] <= 0) {
        // A day with nothing: a ghost rail, there from the first frame;
        // the highlighted one (today) in the accent.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - _stub, w, _stub),
            const Radius.circular(2),
          ),
          Paint()..color = lit ? look.accent : look.rail,
        );
        continue;
      }
      if (h <= 0) continue;
      final rect = Rect.fromLTWH(x, size.height - h, w, h);
      final fill =
          colors?.elementAtOrNull(i) ?? (lit ? look.accent : look.rail);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, r), Paint()..color = fill);
      if (lit) _outline(canvas, rect, r);
    }
    final lineH = usualLineHeight(values, plot, usual);
    if (lineH != null) {
      final dash = Paint()
        ..color = look.ink
        ..strokeWidth = 1.5;
      void dashed(double y, double from, double to) {
        for (var x = from; x < to; x += 7) {
          canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, to), y), dash);
        }
      }

      dashed(size.height - lineH, 0, size.width);
      if (label != null) {
        dashed(label.height / 2, 0, 16);
        label.paint(canvas, const Offset(20, 0));
      }
    }
    label?.dispose();
  }

  void _outline(Canvas canvas, Rect rect, Radius r) => canvas.drawRRect(
    RRect.fromRectAndRadius(rect.deflate(1), r),
    Paint()
      ..color = look.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );

  @override
  bool shouldRepaint(_ColumnsPainter old) =>
      old.t != t ||
      !listEquals(old.values, values) ||
      old.usual != usual ||
      old.usualLabel != usualLabel ||
      !listEquals(old.colors, colors) ||
      old.look != look ||
      old.highlight != highlight ||
      old.beat != beat ||
      old.scaler != scaler;
}
