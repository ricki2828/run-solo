import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// [v] as a distance along a track [width] wide showing [min]..[max],
/// clamped to the track (a value off the scale sits at its end). A value
/// that is not a number sits at the start; a scale that is not one puts
/// everything in the middle.
double trackX(double v, double min, double max, double width) {
  if (!min.isFinite || !max.isFinite || max <= min) return width / 2;
  if (v.isNaN) return 0;
  return ((v - min) / (max - min)).clamp(0.0, 1.0) * width;
}

/// 4. Usual-band range: a pill track with the runner's usual band shaded and
/// today's dot on it. Calm: the dot glides in from the band's middle
/// (220 ms). Moment: the band opens from its middle, the dot glides, one
/// pulse (700 ms). Sparse (no band yet): an open track and [building]
/// ("Building usual · 2/7") under it; no value: no dot.
class UsualBandRange extends StatelessWidget {
  const UsualBandRange({
    super.key,
    required this.value,
    required this.low,
    required this.high,
    required this.min,
    required this.max,
    this.building,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  });

  final double? value;

  /// The usual band; null while it is still being built.
  final double? low;
  final double? high;

  /// The track's ends.
  final double min;
  final double max;

  /// Said under an open track.
  final String? building;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 700);
  static const double _track = 10;
  static const double _dot = 7;

  bool get _hasBand =>
      low != null &&
      high != null &&
      low!.isFinite &&
      high!.isFinite &&
      high! >= low!;

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final note = building;
    return visualSemantics(
      semanticLabel,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: _dot * 2 + 8,
            width: double.infinity,
            child: VisualClock(
              beat: beat,
              moment: moment,
              play: play,
              t: t,
              builder: (context, t) => CustomPaint(
                painter: _BandPainter(
                  value: value != null && value!.isFinite ? value : null,
                  low: _hasBand ? low : null,
                  high: _hasBand ? high : null,
                  min: min,
                  max: max,
                  look: l,
                  beat: beat,
                  t: t,
                ),
              ),
            ),
          ),
          if (!_hasBand && note != null) ...[
            const SizedBox(height: 4),
            Text(note, style: l.label),
          ],
        ],
      ),
    );
  }
}

class _BandPainter extends CustomPainter {
  _BandPainter({
    required this.value,
    required this.low,
    required this.high,
    required this.min,
    required this.max,
    required this.look,
    required this.beat,
    required this.t,
  });

  final double? value;
  final double? low;
  final double? high;
  final double min;
  final double max;
  final VisualLook look;
  final VisualBeat beat;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    const tr = UsualBandRange._track;
    const dr = UsualBandRange._dot;
    final y = size.height / 2;
    // The dot's centre never leaves the track's rounded ends.
    final w = size.width - 2 * dr;
    double x(double v) => dr + trackX(v, min, max, w);
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, y - tr / 2, size.width, tr),
      const Radius.circular(tr / 2),
    );
    final lo = low, hi = high;
    if (lo == null || hi == null) {
      // Still building: an open (outlined) track.
      canvas.drawRRect(
        track.deflate(0.75),
        Paint()
          ..color = look.rail
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    } else {
      canvas.drawRRect(track, Paint()..color = look.rail);
      final open = beat == VisualBeat.calm
          ? 1.0
          : momentCurve.transform(seg(t, 0, 0.55));
      final mid = (x(lo) + x(hi)) / 2;
      final half = math.max(tr / 2, (x(hi) - x(lo)) / 2 + tr / 2) * open;
      if (half > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              mid - half,
              y - tr / 2 - 2,
              mid + half,
              y + tr / 2 + 2,
            ),
            const Radius.circular(tr / 2 + 2),
          ),
          Paint()..color = look.accent.withValues(alpha: 0.28),
        );
      }
    }
    final v = value;
    if (v == null) return;
    final to = x(v);
    final from = lo != null && hi != null ? (x(lo) + x(hi)) / 2 : to;
    final glide = beat == VisualBeat.calm
        ? outCubic(t)
        : momentCurve.transform(seg(t, 0.3, 0.85));
    final at = Offset(lerpD(from, to, glide), y);
    if (beat == VisualBeat.moment && t > 0.8 && t < 1) {
      // One pulse as it lands.
      final q = seg(t, 0.8, 1);
      canvas.drawCircle(
        at,
        dr + 8 * q,
        Paint()..color = look.ink.withValues(alpha: 0.25 * (1 - q)),
      );
    }
    canvas.drawCircle(at, dr + 2, Paint()..color = look.surface);
    canvas.drawCircle(at, dr, Paint()..color = look.ink);
  }

  @override
  bool shouldRepaint(_BandPainter old) =>
      old.t != t ||
      old.value != value ||
      old.low != low ||
      old.high != high ||
      old.min != min ||
      old.max != max ||
      old.beat != beat ||
      old.look != look;
}
