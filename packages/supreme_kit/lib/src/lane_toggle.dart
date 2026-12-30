import 'package:flutter/material.dart';

import 'haptics.dart';
import 'look.dart';
import 'tokens.dart';

/// A labelled switch; the whole row is the target.
class LaneToggle extends StatelessWidget {
  const LaneToggle({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.look,
  });

  final String label;
  final bool value;

  /// Null: dimmed and not tappable.
  final ValueChanged<bool>? onChanged;
  final KitLook? look;

  void _flip() {
    SupremeHaptics.tick();
    onChanged?.call(!value);
  }

  @override
  Widget build(BuildContext context) {
    final look = this.look ?? KitLook.of(context);
    final enabled = onChanged != null;
    final still = MediaQuery.disableAnimationsOf(context);
    final row = Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: look.bodyAt(16, 22, weight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 12),
        RepaintBoundary(child: _track(look, still)),
      ],
    );
    return Semantics(
      container: true,
      toggled: value,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? _flip : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? _flip : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: enabled ? row : Opacity(opacity: 0.4, child: row),
        ),
      ),
    );
  }

  Widget _track(KitLook look, bool still) => ClipRRect(
    borderRadius: BorderRadius.circular(17),
    child: SizedBox(
      width: 60,
      height: 34,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: look.toggleOff),
          AnimatedOpacity(
            opacity: value ? 1 : 0,
            duration: still ? Duration.zero : SupremeMotion.quick,
            curve: SupremeMotion.standard,
            child: ColoredBox(color: look.accent),
          ),
          Positioned(
            left: 3,
            top: 3,
            width: 28,
            height: 28,
            child: AnimatedSlide(
              offset: Offset(value ? 26 / 28 : 0, 0),
              duration: still ? Duration.zero : SupremeMotion.base,
              curve: SupremeMotion.emphasized,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: look.onAccent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
