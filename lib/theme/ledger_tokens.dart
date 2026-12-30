import 'package:flutter/material.dart';

import 'supreme.dart';
import 'tokens.dart';
import 'typography.dart';

/// "Ledger" tokens (docs/design/ledger-spec.md, shared by the fitness apps).
/// Names match the spec's token table; add, don't rename. Ground, ink,
/// hairline and hero values are the Supreme system's warm paper.
abstract final class Ledger {
  static const Color bg = Color(0xFFF6F6F2);
  static const Color card = Color(0xFFFFFFFF);
  static const Color card2 = Color(0xFFECEAE2);
  static const Color divider = SupremePalette.line200;
  static const Color text = Color(0xFF111317);
  static const Color text2 = Color(0xFF4A4F5C);

  /// The quiet half of a two-tone line: readable grey, 4.9:1 on a card.
  static const Color textQuiet = Color(0xFF6B7080);
  static const Color text3 = Color(0xFF626878);

  /// 4.58:1 on [card2]; the greener #1B7A44 was 4.45:1 there.
  static const Color success = Color(0xFF1A7842);
  static const Color warning = Color(0xFF8A6100);
  static const Color error = Color(0xFFC42B2B);

  /// Run Supreme's one pastel. Text on it uses the two inks, never [text].
  static const Color hero = SupremePalette.runSoft;
  static const Color heroInk = Color(0xFF0D111A);
  static const Color heroInkMuted = Color(0xFF3A4663);

  /// Soft card shadow (spec v2 section 1): white on bg is only 1.09:1.
  static const List<BoxShadow> shadowCard = [
    BoxShadow(color: Color(0x1414161B), blurRadius: 3, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x0A14161B), blurRadius: 16, offset: Offset(0, 6)),
  ];

  static const double radiusCard = 20;
  static const double radiusHero = 24;
  static const double radiusButton = 16;
  static const double radiusChip = 8;
  static const double screenSide = 20;
  static const double screenSideNarrow = 16;
  static const double narrowBelow = 380;
  static const double cardGap = 12;
  static const double cardPad = 18;
  static const double heroPad = 22;
  static const double rowMin = 56;

  static const Duration standard = Duration(milliseconds: 270);
  static const Duration feedback = Duration(milliseconds: 150);
  static const Curve curve = Cubic(0.22, 1, 0.36, 1);
  static const Duration heroAdvance = Duration(seconds: 7);
  static const Duration heroResumeAfterTouch = Duration(seconds: 12);

  static double side(BuildContext context) =>
      MediaQuery.sizeOf(context).width < narrowBelow
      ? screenSideNarrow
      : screenSide;
}

/// The app theme: the light base with Supreme's paper, cards, sheets and
/// buttons. The live record screen builds its own dark theme and never passes
/// through here.
ThemeData ledgerTheme(ThemeData base) {
  final t = base.extension<RunSoloTokens>()!;
  final ledger = t.copyWith(
    bgBase: Ledger.bg,
    bgRaised: Ledger.card,
    bgSunken: Ledger.card2,
    lineHair: Ledger.divider,
    inkPrimary: Ledger.text,
    inkSecondary: Ledger.text2,
    inkMuted: Ledger.text3,
    // A disabled label still reads on a card (5.57:1) and looks off.
    inkDisabled: Ledger.text3,
    semWarn: Ledger.warning,
  );
  WidgetStateProperty<Color?> selected(Color on, Color off) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? on : off,
      );
  const accent = SupremePalette.run;
  return base.copyWith(
    scaffoldBackgroundColor: Ledger.bg,
    canvasColor: Ledger.bg,
    dividerColor: Ledger.divider,
    colorScheme: base.colorScheme.copyWith(
      surface: Ledger.bg,
      surfaceContainer: Ledger.card,
      surfaceContainerLowest: Ledger.card2,
      onSurface: Ledger.text,
      onSurfaceVariant: Ledger.text2,
      primary: Ledger.text,
      onPrimary: Ledger.bg,
      outlineVariant: Ledger.divider,
    ),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Ledger.bg,
      foregroundColor: Ledger.text,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: Ledger.card,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: SupremePalette.line200),
        borderRadius: BorderRadius.circular(SupremeShapes.rMd),
      ),
    ),
    // Pickers and dialogs match the Ledger sheets.
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: Ledger.card,
      titleTextStyle: RunSoloType.title28.copyWith(color: Ledger.text),
      contentTextStyle: RunSoloType.body15.copyWith(color: Ledger.text2),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SupremeShapes.rLg),
      ),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: Ledger.card,
      modalBackgroundColor: Ledger.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(SupremeShapes.rLg),
        ),
      ),
    ),
    // Same shape and cobalt as Home's Start.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: SupremePalette.bgCard,
        minimumSize: const Size.fromHeight(64),
        shape: const StadiumBorder(),
        textStyle: RunSoloType.title28,
      ),
    ),
    switchTheme: base.switchTheme.copyWith(
      thumbColor: selected(SupremePalette.bgCard, Ledger.text2),
      trackColor: selected(accent, Ledger.card2),
      trackOutlineColor: selected(accent, Ledger.text2),
    ),
    radioTheme: RadioThemeData(fillColor: selected(accent, Ledger.text2)),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(color: accent),
    textTheme: base.textTheme.apply(
      bodyColor: Ledger.text,
      displayColor: Ledger.text,
    ),
    extensions: [
      ...base.extensions.values.where(
        (e) => e is! RunSoloTokens && e is! SupremeTheme,
      ),
      ledger,
      SupremeTheme.run,
    ],
  );
}

/// True under [ledgerTheme]: shared widgets drop their outline there (spec:
/// borderless cards).
bool onLedger(RunSoloTokens t) => t.bgBase == Ledger.bg;

/// The spec's secondary button (card2, no outline) for an [OutlinedButton] on
/// a Ledger page; null elsewhere. Per button, not a theme entry: the hero's
/// own outlined buttons sit on pastel and would take the dark fill.
ButtonStyle? ledgerSecondary(RunSoloTokens t) => onLedger(t)
    ? OutlinedButton.styleFrom(
        backgroundColor: Ledger.card2,
        foregroundColor: Ledger.text,
        side: BorderSide.none,
        minimumSize: const Size(48, 48),
        shape: const StadiumBorder(),
      )
    : null;

/// What a dialog button does: [primary] is the affirmative, [destructive]
/// loses something.
enum DialogAction { quiet, primary, destructive }

/// A dialog's pill button. Per button, not a theme entry: a TextButton theme
/// would repaint every text link in the app.
ButtonStyle dialogButton([DialogAction action = DialogAction.quiet]) =>
    TextButton.styleFrom(
      backgroundColor: action == DialogAction.primary
          ? SupremePalette.run
          : Ledger.card2,
      foregroundColor: switch (action) {
        DialogAction.quiet => Ledger.text,
        DialogAction.primary => SupremePalette.bgCard,
        DialogAction.destructive => Ledger.error,
      },
      minimumSize: const Size(64, 48),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      shape: const StadiumBorder(),
      textStyle: RunSoloType.body15.copyWith(fontWeight: FontWeight.w700),
    );
