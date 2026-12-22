import 'package:flutter/material.dart';

import 'haptics.dart';
import 'icon.dart';
import 'icon_data.dart';
import 'icons.g.dart';
import 'lane_pressable.dart';
import 'look.dart';

/// A screen before there is anything on it: a spot drawing that draws on
/// once, what is missing, what will come, and the one thing to do.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    required this.body,
    required this.button,
    required this.onPressed,
    this.spot = SupremeIcons.spot,
    this.timing,
    this.buttonIcon,
    this.look,
  });

  final String title;
  final String body;
  final String button;
  final VoidCallback? onPressed;
  final SupremeIconData spot;

  /// Null: [runSpot] for the running spot, else the kit's draw-on.
  final LaneDraw? timing;
  final SupremeIconData? buttonIcon;
  final KitLook? look;

  /// The bend runs first, outside lane in; then the shoe lands on it.
  static const LaneDraw runSpot = LaneDraw.steps([
    LaneStep(490, 900),
    LaneStep(430, 900),
    LaneStep(370, 900),
    LaneStep(310, 900),
    LaneStep(250, 900),
    LaneStep(800, 560),
    LaneStep(940, 560),
    LaneStep(1220, 200),
    LaneStep(1280, 200),
    LaneStep(1340, 200),
  ]);

  @override
  Widget build(BuildContext context) {
    final look = this.look ?? KitLook.of(context);
    final icon = buttonIcon;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 24, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: SupremeIconDraw(
              spot,
              size: 120,
              color: look.ink,
              zoneColors: look.zones,
              timing:
                  timing ??
                  (spot == SupremeIcons.spot ? runSpot : const LaneDraw()),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: look.bodyAt(18, 24, weight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            body,
            textAlign: TextAlign.center,
            style: look.bodyAt(15, 21, color: look.inkMuted),
          ),
          const SizedBox(height: 16),
          LanePressable(
            onTap: onPressed,
            color: look.accent,
            minHeight: 56,
            haptic: SupremeHaptic.tick,
            semanticLabel: button,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    SupremeIcon(icon, size: 24, color: look.onAccent),
                    const SizedBox(width: 10),
                  ],
                  Flexible(
                    child: Text(
                      button,
                      style: look.bodyAt(
                        17,
                        22,
                        color: look.onAccent,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
