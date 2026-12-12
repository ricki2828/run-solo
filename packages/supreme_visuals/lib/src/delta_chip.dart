import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'look.dart';
import 'play.dart';

/// Which way a change reads.
enum DeltaTone { better, worse, neutral }

/// The tone of a change of [delta] where higher is better (or lower, with
/// [lowerIsBetter]); within [deadband] either side it is neutral.
DeltaTone deltaTone(
  double delta, {
  bool lowerIsBetter = false,
  double deadband = 0,
}) {
  if (delta.abs() <= deadband) return DeltaTone.neutral;
  final up = delta > 0;
  return up != lowerIsBetter ? DeltaTone.better : DeltaTone.worse;
}

/// A signed figure: "+12", "−0:38" (a true minus), "0" with no sign.
String signed(String magnitude, double delta) =>
    delta > 0 ? '+$magnitude' : (delta < 0 ? '−$magnitude' : magnitude);

/// 7a. Delta chip: a signed change against the runner's own usual
/// ("+12% vs usual"), tinted by [tone]. A new figure cross-fades in (200
/// ms; at once with reduced motion). Sparse: a neutral chip ("Week 1").
class DeltaChip extends StatelessWidget {
  const DeltaChip({
    super.key,
    required this.text,
    this.tone = DeltaTone.neutral,
    this.look,
    this.semanticLabel,
  });

  final String text;
  final DeltaTone tone;
  final VisualLook? look;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final (fg, bg) = switch (tone) {
      DeltaTone.better => (l.up, l.upSoft),
      DeltaTone.worse => (l.down, l.downSoft),
      DeltaTone.neutral => (l.ink, l.neutralSoft),
    };
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: AnimatedSwitcher(
        duration: still ? Duration.zero : const Duration(milliseconds: 200),
        child: Container(
          key: ValueKey('$text/$tone'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            text,
            maxLines: 1,
            style: l.value.copyWith(
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

/// 7b. Evidence meter: [of] ticks, [filled] of them lit (checks passed,
/// runs towards a milestone, days towards a usual). Calm: lit at once
/// (220 ms fade). Moment: the ticks sweep on in turn (600 ms). Sparse:
/// all unlit. Many ticks narrow to fit the width; a count below zero
/// shows none. It measures its width with a LayoutBuilder, so it cannot sit
/// where intrinsic sizes are asked for (IntrinsicWidth, a Table's
/// IntrinsicColumnWidth).
class EvidenceMeter extends StatelessWidget {
  const EvidenceMeter({
    super.key,
    required this.filled,
    required this.of,
    this.color,
    this.tickWidth = 14,
    this.beat = VisualBeat.calm,
    this.play = true,
    this.t,
    this.look,
    this.semanticLabel,
  });

  final int filled;
  final int of;

  /// Lit ticks; the look's accent when null.
  final Color? color;
  final double tickWidth;
  final VisualBeat beat;
  final bool play;
  final double? t;
  final VisualLook? look;
  final String? semanticLabel;

  static const Duration moment = Duration(milliseconds: 600);

  @override
  Widget build(BuildContext context) {
    final l = look ?? VisualLook.of(context);
    final n = math.max(0, of);
    final lit = filled.clamp(0, n);
    final on = color ?? l.accent;
    return visualSemantics(
      semanticLabel ?? '$lit of $n',
      LayoutBuilder(
        builder: (context, box) {
          const gap = 4.0;
          // As wide as asked, narrower when that would overflow.
          final tick = n == 0 || !box.maxWidth.isFinite
              ? tickWidth
              : math.max(
                  1.0,
                  math.min(tickWidth, (box.maxWidth - gap * (n - 1)) / n),
                );
          return VisualClock(
            beat: beat,
            moment: moment,
            play: play,
            t: t,
            builder: (context, t) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < n; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Container(
                    width: tick,
                    height: 8,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: i < lit
                          ? Color.lerp(
                              l.rail,
                              on,
                              beat == VisualBeat.calm
                                  ? outCubic(t)
                                  : outCubic(
                                      seg(t, i / n * 0.6, i / n * 0.6 + 0.4),
                                    ),
                            )
                          : l.rail,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
