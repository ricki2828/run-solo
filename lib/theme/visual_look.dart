import 'package:flutter/material.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import 'hero_colour.dart';
import 'ledger_tokens.dart';
import 'supreme.dart';
import 'typography.dart';

/// Run's colours and type for the shared visuals (packages/supreme_visuals).
/// The kit holds no colour; Gym and Health give theirs the same way.
abstract final class RunVisualLook {
  static const List<FontFeature> _tabular = [FontFeature.tabularFigures()];

  /// On a white card.
  static final VisualLook card = VisualLook(
    ink: Ledger.text,
    inkMuted: Ledger.text2,
    rail: Ledger.card2,
    surface: Ledger.card,
    accent: SupremePalette.run,
    ghost: Ledger.textQuiet.withValues(alpha: 0.45),
    up: Ledger.success,
    upSoft: Ledger.success.withValues(alpha: 0.12),
    down: Ledger.error,
    downSoft: Ledger.error.withValues(alpha: 0.10),
    neutralSoft: Ledger.card2,
    label: RunSoloType.kicker.copyWith(color: Ledger.text2, height: 1.2),
    value: RunSoloType.label13.copyWith(
      color: Ledger.text,
      fontFeatures: _tabular,
    ),
  );

  /// On the Home hero's pastel: the hero's own inks, rails tinted from them.
  static final VisualLook hero = card.copyWith(
    ink: Ledger.heroInk,
    inkMuted: Ledger.heroInkMuted,
    rail: Ledger.heroInkMuted.withValues(alpha: 0.16),
    surface: Ledger.hero,
    ghost: Ledger.heroInkMuted.withValues(alpha: 0.40),
    neutralSoft: Ledger.card,
    label: RunSoloType.kicker.copyWith(color: Ledger.heroInkMuted, height: 1.2),
    value: RunSoloType.label13.copyWith(
      color: Ledger.heroInk,
      fontFeatures: _tabular,
    ),
  );

  /// On the Home hero's cobalt field: white marks, lime for now, chips that
  /// read on cobalt (lime for better, white for worse, a white wash for
  /// neither).
  static final VisualLook onCobalt = card.copyWith(
    ink: HeroColour.onField,
    inkMuted: HeroColour.onField,
    rail: HeroColour.rail,
    // White, not cobalt: the lane strip rings each dot in the surface
    // colour, and a white ring is what separates a dot from the field.
    surface: HeroColour.onField,
    accent: HeroColour.lime,
    ghost: HeroColour.mark,
    up: HeroColour.onLime,
    upSoft: HeroColour.lime,
    down: Ledger.error,
    downSoft: HeroColour.onField,
    neutralSoft: HeroColour.chipNeutral,
    label: RunSoloType.kicker.copyWith(color: HeroColour.onField, height: 1.2),
    value: RunSoloType.label13.copyWith(
      color: HeroColour.onField,
      fontFeatures: _tabular,
    ),
  );
}
