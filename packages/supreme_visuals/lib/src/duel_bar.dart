import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// Bar lengths (0..1) for [now] and [then]. Two close figures (23:03 and
/// 23:41) would draw two near-equal bars from zero, so the scale starts at
/// [floor] of the smaller one: the larger fills the track and the gap
/// between them shows. Alone, [now] fills it. Null [then] stays null. A
/// figure of zero or less, or not a number, has no bar (never a full one);
/// the other then fills the track alone.
(double, double?) duelFractions(
  double now,
  double? then, {
  double floor = 0.8,
}) {
  bool ok(double v) => v.isFinite && v > 0;
  if (!ok(now)) return (0, then == null ? null : (ok(then) ? 1 : 0));
  if (then == null) return (1, null);
  if (!ok(then)) return (1, 0);
  final hi = math.max(now, then);
  final base = math.min(now, then) * floor;
  double f(double v) =>
      hi <= base ? 1 : ((v - base) / (hi - base)).clamp(0.0, 1.0);
  return (f(now), f(then));
}

/// 5. Duel bar: Now against Then (a previous best, an earlier estimate), one
/// bar each with its figure. Calm: both fill together (220 ms). Moment:
/// Then first, Now overtaking, one ring when Now is the better (720 ms).
/// Sparse (no Then): Now alone and [baselineLabel].
class DuelBar extends StatelessWidget {
  const DuelBar({
    super.key,
    required this.now,
    required this.nowLabel,
    required this.nowText,
    this.then,
    this.thenLabel,
    this.thenText,
    this.lowerIsBetter = false,
    this.baselineLabel = 'Baseline set',
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  });

  final double now;
  final String nowLabel;
  final String nowText;
  final double? then;
  final String? thenLabel;
  final String? thenText;

  /// Times: the shorter bar is the better one.
  final bool lowerIsBetter;

  /// Under Now alone; null for none.
  final String? baselineLabel;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 720);
  static const double _bar = 10;

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final (fNow, fThen) = duelFractions(now, then);
    final prev = then;
    final better = prev != null && (lowerIsBetter ? now < prev : now > prev);
    TableRow row(String label, String text, bool lit, Widget bar) => TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Text(
            label,
            maxLines: 1,
            style: l.label.copyWith(color: lit ? l.ink : l.inkMuted),
          ),
        ),
        SizedBox(height: _bar + 12, child: bar),
        Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Text(
            text,
            maxLines: 1,
            textAlign: TextAlign.right,
            style: l.value.copyWith(color: lit ? l.ink : l.inkMuted),
          ),
        ),
      ],
    );
    return visualSemantics(
      semanticLabel,
      VisualClock(
        beat: beat,
        moment: moment,
        play: play,
        t: t,
        builder: (context, t) {
          final calm = beat == VisualBeat.calm;
          final pThen = calm ? outCubic(t) : outCubic(seg(t, 0, 0.5));
          final pNow = calm
              ? outCubic(t)
              : momentCurve.transform(seg(t, 0.17, 1));
          final ring = !calm && better && t > 0.67 && t < 1
              ? seg(t, 0.67, 1)
              : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: IntrinsicColumnWidth(),
                  1: FlexColumnWidth(),
                  2: IntrinsicColumnWidth(),
                },
                children: [
                  if (prev != null && fThen != null)
                    row(
                      thenLabel ?? '',
                      thenText ?? '',
                      false,
                      CustomPaint(
                        painter: _BarPainter(
                          fraction: fThen * pThen,
                          color: l.ghost,
                          track: l.rail,
                        ),
                      ),
                    ),
                  row(
                    nowLabel,
                    nowText,
                    true,
                    CustomPaint(
                      painter: _BarPainter(
                        fraction: fNow * pNow,
                        color: l.accent,
                        track: l.rail,
                        ring: ring,
                        ringColor: l.accent,
                      ),
                    ),
                  ),
                ],
              ),
              if (prev == null && baselineLabel != null) ...[
                const SizedBox(height: 2),
                Text(baselineLabel!, style: l.label),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.fraction,
    required this.color,
    required this.track,
    this.ring,
    this.ringColor,
  });

  final double fraction;
  final Color color;
  final Color track;
  final double? ring;
  final Color? ringColor;

  @override
  void paint(Canvas canvas, Size size) {
    const h = DuelBar._bar;
    final y = (size.height - h) / 2;
    const r = Radius.circular(h / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, y, size.width, h), r),
      Paint()..color = track,
    );
    final w = size.width * fraction.clamp(0.0, 1.0);
    if (w <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, y, math.max(w, h), h), r),
      Paint()..color = color,
    );
    final q = ring;
    if (q != null) {
      canvas.drawCircle(
        Offset(math.max(w, h) - h / 2, y + h / 2),
        h / 2 + 2 + 6 * q,
        Paint()
          ..color = (ringColor ?? color).withValues(alpha: 1 - q)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.fraction != fraction ||
      old.color != color ||
      old.track != track ||
      old.ring != ring;
}
