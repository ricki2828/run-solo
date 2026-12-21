import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../theme/lanes.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/pack_look.dart';
import '../theme/theme.dart';
import 'home_b/block_chip.dart';
import 'pressable.dart';

/// Direction B run card: the run type's colour as a light wash with a 6 dp
/// accent down the left edge, on the light page, like Home's lane cards.
/// History rows, Home's recent activity, board cards and ranked rows all
/// wear it. The accent is the run type's colour (colour means the run
/// type; cyan stays PB/best, mint faster, vermillion slower).
class RunCard extends StatelessWidget {
  const RunCard({
    super.key,
    required this.accent,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.all(Space.x16),
    this.margin = EdgeInsets.zero,
    this.wash = PackLook.laneTint,
    this.onSheet = false,
    this.best = false,
  });

  /// A PB or board best. Said, not read off [accent]: Laps is cyan too.
  final bool best;

  /// On a sheet, whose fill is the card colour: Ledger steps one down.
  final bool onSheet;

  final Color accent;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  /// How strongly [accent] tints the card.
  final double wash;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    // Ledger: a plain dark card, the type colour left to the pill and the
    // data. The bar stays only for the best (cyan means PB), and a selected
    // row (a stronger wash) is lifted towards the ink.
    final ledger = onLedger(t);
    final bar = !ledger || best;
    final plain = wash > PackLook.laneTint
        ? Color.alphaBlend(t.inkPrimary.withValues(alpha: 0.14), t.bgRaised)
        : onSheet
        ? t.bgSunken
        : t.bgRaised;
    return Padding(
      padding: margin,
      child: Pressable(
        enabled: onTap != null || onLongPress != null,
        child: Material(
          color: ledger
              ? plain
              : Color.alphaBlend(accent.withValues(alpha: wash), t.bgRaised),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              ledger ? Ledger.radiusCard : Radii.card,
            ),
            side: SupremeTheme.maybeOf(context) == null
                ? BorderSide.none
                : const BorderSide(color: SupremePalette.line200),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (bar) Container(width: 6, color: accent),
                  Expanded(
                    child: Padding(padding: padding, child: child),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The run type's name as a pill in the type colour ("FREE", "4x4"), ink
/// picked for contrast on the fill.
class RunTypePill extends StatelessWidget {
  const RunTypePill({super.key, required this.label, required this.fill});

  final String label;
  final Color fill;

  @override
  Widget build(BuildContext context) =>
      BlockChip(label: label, fill: fill, ink: readableOn(fill));
}

/// A board's colour: its run type's, never cyan (cyan is the best).
Color boardAccent(RunSoloTokens t, engine.BoardKind kind) => switch (kind) {
  engine.BoardKind.interval => t.typeIntervals,
  engine.BoardKind.cooper => t.typeTests,
  engine.BoardKind.course || engine.BoardKind.goalDistance => t.typeGoal,
  engine.BoardKind.bestEffort || engine.BoardKind.distanceInTime => t.typeFree,
};
