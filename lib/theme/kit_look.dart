import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'hero_colour.dart';
import 'ledger_tokens.dart';
import 'supreme.dart';
import 'typography.dart';
import 'zones.dart';

/// Run's colours and type for the shared icons and pieces
/// (packages/supreme_kit). The kit holds no colour of its own.
abstract final class RunKitLook {
  /// On the app's light pages.
  static final KitLook page = KitLook(
    ink: Ledger.text,
    inkMuted: Ledger.text2,
    inkQuiet: Ledger.text3,
    ground: Ledger.bg,
    surface: Ledger.card,
    hero: Ledger.hero,
    onInk: Ledger.card,
    accent: SupremePalette.run,
    onAccent: SupremePalette.bgCard,
    // They run on an ink button: the pale blue, then the bright one.
    lapOuter: SupremePalette.runSoft,
    lapInner: SupremePalette.beatBlue,
    quietFill: Ledger.card2,
    rail: Ledger.heroInkMuted.withValues(alpha: 0.16),
    toggleOff: Ledger.text3,
    zones: HrZones.backgrounds.sublist(1),
    glint: HeroColour.lime,
    display: const TextStyle(
      fontFamily: RunSoloType.display,
      fontWeight: FontWeight.w800,
      height: 0.92,
      leadingDistribution: TextLeadingDistribution.even,
      fontFeatures: RunSoloType.tabular,
    ),
    body: const TextStyle(
      fontFamily: RunSoloType.ui,
      fontWeight: FontWeight.w500,
      leadingDistribution: TextLeadingDistribution.even,
    ),
  );
}
