import 'package:flutter/material.dart';

import 'ledger_tokens.dart';
import 'pack_look.dart';
import 'supreme.dart';
import 'tokens.dart';

/// The bold colour fields (Ricki's pick, direction A, 14-Dec-2026). Each
/// floods with the colour of what it means: cobalt is effort (next session),
/// teal is done (a run's own page), violet is where you stand in the pack
/// (Progress). White type on all three; lime is the reward. One field a
/// screen: on Home only the next session floods, and the last run and the
/// pack keep teal and violet as type on white cards (29-Dec-2026).
///
/// Contrast (WCAG), pinned in test/hero_colour_test.dart: white on cobalt
/// 4.81, on teal 4.77, on violet 6.11; ink on lime 14.8; lime on violet 4.78.
abstract final class HeroColour {
  /// Next session.
  static const Color cobalt = SupremePalette.run;

  /// Last run (the light theme's arc teal).
  static const Color teal = NightSessionLight.accentArc;

  /// Pack standing.
  static const Color violet = PackLook.violet;

  /// The reward: a level gained, the YOU marker.
  static const Color lime = Color(0xFFC6F442);

  /// Text and marks on every field.
  static const Color onField = Color(0xFFFFFFFF);

  /// Text on [lime].
  static const Color onLime = Ledger.heroInk;

  /// The ghost numeral behind the next session: white at this strength. 5% is
  /// the look but drops white text to 4.44:1 where they touch; 3% keeps 4.57.
  static const double ghostAlpha = 0.03;

  /// Marks that must read as graphics (3:1) on a field: white at this
  /// strength is 3.18:1 on cobalt, 3.14:1 on teal and 3.82:1 on violet.
  static const double markAlpha = 0.70;

  /// Quiet rails and tracks, decorative only.
  static const double railAlpha = 0.35;

  /// A panel laid on the violet field (the pack histogram, a down chip). At
  /// 12% white, white type on it is 4.83:1; the old 20% was 4.12:1.
  static const double panelAlpha = 0.12;

  /// A neutral chip on cobalt: a deeper blue, so white type on it is 6.47:1
  /// (white at 22% over cobalt was 3.28:1).
  static const Color chipNeutral = Color(0xFF1F57C7);

  /// A button on the violet field: a deeper violet, so white type on it is
  /// 7.9:1 (on [panel] it was 4.8:1).
  static const Color violetAction = Color(0xFF5B2FC8);

  /// The numeral ghosted behind a field's text.
  static Color get ghost => onField.withValues(alpha: ghostAlpha);

  /// Marks (bars, outlines) on a field.
  static Color get mark => onField.withValues(alpha: markAlpha);

  /// Rails and tracks on a field.
  static Color get rail => onField.withValues(alpha: railAlpha);

  /// The violet field's panel.
  static Color get panel => onField.withValues(alpha: panelAlpha);
}
