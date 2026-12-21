import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import 'after_run_reveal.dart';
import 'pressable.dart';

/// A10.3 board chip: a hairline rank ("#2 of 4 tests"), a first entry
/// ("First test on your board"), or a PB: a plain Bone text line led by one
/// small cyan diamond, which flashes once (600-900 ms into the result's
/// reveal). Cyan is only for a PB. 36 dp tall inside a 56 dp hit area.
class RankChip extends StatefulWidget {
  const RankChip({
    super.key,
    required this.label,
    this.pb = false,
    this.celebrate = true,
    this.haptics = true,
    this.still = false,
    this.onTap,
  });

  final String label;

  /// A new best: cyan diamond marker; it flashes unless [celebrate] is false.
  final bool pb;
  final bool celebrate;
  final bool haptics;

  /// The app's reduced-motion setting: no flash or ring.
  final bool still;
  final VoidCallback? onTap;

  @override
  State<RankChip> createState() => _RankChipState();
}

class _RankChipState extends State<RankChip>
    with SingleTickerProviderStateMixin {
  /// One cyan flash on the marker in the last third of 900 ms (600-900 ms),
  /// so it lands with the verdict word.
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  bool _started = false;
  ValueNotifier<bool>? _skipped;

  /// A tap past the after-run reveal ends the flash and ring too.
  void _rest() {
    if (_skipped?.value ?? false) _flash.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final skipped = AfterRunReveal.maybeOf(context)?.skipped;
    if (skipped != _skipped) {
      _skipped?.removeListener(_rest);
      _skipped = skipped?..addListener(_rest);
    }
    if (_started || !widget.pb || !widget.celebrate) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations ||
        widget.still ||
        (_skipped?.value ?? false)) {
      _flash.value = 1; // reduced motion: the resting marker, no movement
    } else {
      _flash.forward();
    }
    if (widget.haptics) HapticFeedback.mediumImpact();
  }

  @override
  void dispose() {
    _skipped?.removeListener(_rest);
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final pb = widget.pb;
    final chip = Container(
      key: ValueKey(pb ? 'pb-chip' : 'rank-chip'),
      // 36 dp for one line; a long label wraps rather than overflow.
      constraints: const BoxConstraints(minHeight: 36),
      padding: EdgeInsets.symmetric(
        horizontal: pb ? 0 : Space.x16,
        vertical: Space.x4,
      ),
      decoration: pb
          ? null
          : BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.pill),
              color: onLedger(t) ? Ledger.card2 : null,
              border: onLedger(t) ? null : Border.all(color: t.lineHair),
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // A drawn diamond: the bundled fonts carry no ◆ glyph.
          if (pb) ...[
            AnimatedBuilder(
              animation: _flash,
              builder: (context, child) {
                // 0 outside the 600-900 ms window, a 0 -> 1 -> 0 pulse in it.
                final w = ((_flash.value - 2 / 3) * 3).clamp(0.0, 1.0);
                final pulse = math.sin(math.pi * w);
                final marker = Transform.scale(
                  scale: 1 + 0.9 * pulse,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: t.accentArc.withValues(alpha: 0.7 * pulse),
                          blurRadius: 10 * pulse,
                        ),
                      ],
                    ),
                    child: child,
                  ),
                );
                // One ring out from the marker, gone at rest.
                if (w <= 0 || w >= 1) return marker;
                return CustomPaint(
                  key: const ValueKey('pb-ring'),
                  painter: _RingPainter(t.accentArc, w),
                  child: marker,
                );
              },
              child: Transform.rotate(
                angle: 0.785398,
                child: Container(
                  key: const ValueKey('pb-marker'),
                  width: 8,
                  height: 8,
                  color: t.accentArc,
                ),
              ),
            ),
            const SizedBox(width: Space.x12),
          ],
          Flexible(
            child: Text(
              widget.label,
              style: RunSoloType.body15.copyWith(
                color: t.inkPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    // Sized to its label, left-aligned: a list gives it the full width.
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: widget.onTap != null,
        label: widget.label,
        excludeSemantics: true,
        child: Pressable(
          enabled: widget.onTap != null,
          haptic: widget.haptics,
          scale: 0.96,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(Radii.pill),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                child: chip,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A ring that grows from the PB marker and fades; [t] runs 0 to 1.
class _RingPainter extends CustomPainter {
  _RingPainter(this.colour, this.t);
  final Color colour;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero),
      4 + 18 * Curves.easeOut.transform(t),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = colour.withValues(alpha: 1 - t),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.t != t || old.colour != colour;
}
