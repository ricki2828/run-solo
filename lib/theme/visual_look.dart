import 'package:flutter/material.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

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
}
