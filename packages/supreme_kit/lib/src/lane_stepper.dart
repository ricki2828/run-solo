import 'package:flutter/material.dart';

import 'click_number.dart';
import 'haptics.dart';
import 'lane_pressable.dart';
import 'look.dart';

/// Minus, the value, plus. The host owns the value: a tap calls back, the
/// host sends the new [value], and it clicks over whole.
class LaneStepper extends StatelessWidget {
  const LaneStepper({
    super.key,
    required this.value,
    required this.unit,
    required this.onMinus,
    required this.onPlus,
    this.look,
    this.minusLabel = 'Less',
    this.plusLabel = 'More',
  });

  final String value;
  final String unit;

  /// Null at the end of the range.
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  final KitLook? look;
  final String minusLabel;
  final String plusLabel;

  @override
  Widget build(BuildContext context) {
    final look = this.look ?? KitLook.of(context);
    Widget button(String label, bool plus, VoidCallback? onTap) =>
        LanePressable(
          onTap: onTap,
          color: look.ink,
          radius: 24,
          minHeight: 48,
          width: 48,
          haptic: SupremeHaptic.tick,
          semanticLabel: label,
          child: CustomPaint(
            size: const Size.square(22),
            painter: _Sign(look.onInk, plus: plus),
          ),
        );
    return Row(
      children: [
        button(minusLabel, false, onMinus),
        const SizedBox(width: 8),
        Expanded(
          child: MergeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  ClickNumber(value, style: look.displayAt(64)),
                  const SizedBox(width: 8),
                  Text(unit, style: look.displayAt(32)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        button(plusLabel, true, onPlus),
      ],
    );
  }
}

class _Sign extends CustomPainter {
  const _Sign(this.color, {required this.plus});

  final Color color;
  final bool plus;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3;
    canvas.drawLine(const Offset(3, 11), const Offset(19, 11), paint);
    if (plus) {
      canvas.drawLine(const Offset(11, 3), const Offset(11, 19), paint);
    }
  }

  @override
  bool shouldRepaint(_Sign old) => old.color != color || old.plus != plus;
}
