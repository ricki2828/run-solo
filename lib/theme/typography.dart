import 'package:flutter/material.dart';

/// Type scale (design brief §2.2 / §5). Barlow Condensed ExtraBold for display,
/// Plus Jakarta Sans for UI (10-Dec-2026). No Inter, no Roboto.
/// Display never below 28 px. Numbers always tabular.
///
/// The sizes passed to [_display] and [runSize] date from the first Barlow
/// build; the Saira build in between scaled them by 1.05. [_displayScale]
/// keeps the cap height of that build (0.688 x 1.05 over Barlow's 0.700).
/// Barlow is wider, so figures fitted to a width can still come out smaller. Only the 800 face is bundled: w700 renders as it.
abstract final class RunSoloType {
  static const String display = 'Barlow Condensed';
  static const String ui = 'Plus Jakarta Sans';

  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static const double _displayScale = 1.032;

  /// An in-run number's explicit size, scaled the same way: the
  /// readability rule is that no in-run number gets shorter, and a hand-set
  /// `fontSize` skips [_display]'s scale. Pass the old Barlow size.
  static double runSize(double base) => (base * _displayScale).roundToDouble();

  /// A display style at the old Barlow size [base], scaled.
  static TextStyle _display(double base, FontWeight weight) {
    final size = (base * _displayScale).roundToDouble();
    return TextStyle(
      fontFamily: display,
      fontSize: size,
      fontWeight: weight,
      height: 1.0,
      letterSpacing: size * 0.01,
      fontFeatures: tabular,
    );
  }

  static TextStyle _ui(double size, FontWeight weight) => TextStyle(
    fontFamily: ui,
    fontSize: size,
    fontWeight: weight,
    height: 1.35,
    // No tnum here: prose keeps proportional digits. Number columns and the
    // run-screen styles below pass [tabular].
  );

  static final TextStyle display96 = _display(96, FontWeight.w800);

  /// Home's plain-words statement ("7 in 10"), Barlow 800 at ~56 sp.
  static final TextStyle statement56 = _display(54, FontWeight.w800);
  static final TextStyle display64 = _display(64, FontWeight.w800);
  static final TextStyle display44 = _display(44, FontWeight.w700);
  static final TextStyle title28 = _display(28, FontWeight.w700);

  /// Page-level headline (Start's question, Home's progress line).
  static final TextStyle pageHeadline = title28;

  /// The app bar title on every screen.
  static final TextStyle appBarTitle = heading26;
  static final TextStyle heading26 = _display(26, FontWeight.w700);
  static final TextStyle heading19 = _display(19, FontWeight.w800);
  static final TextStyle timer120 = _display(120, FontWeight.w700);
  // Plus Jakarta Sans draws thin: one step up from the Schibsted weights, or
  // small text fails the pixel contrast check.
  static final TextStyle body17 = _ui(17, FontWeight.w500);
  static final TextStyle body15 = _ui(15, FontWeight.w500);
  static final TextStyle label13 = _ui(13, FontWeight.w600);

  /// The smallest text on the record screen (S1, design review 11-Oct): a
  /// caption or note is never under 16 sp, however short the phone.
  static final TextStyle runCaption = _ui(
    16,
    FontWeight.w600,
  ).copyWith(fontFeatures: tabular);
  static final TextStyle runNote = _ui(
    16,
    FontWeight.w500,
  ).copyWith(fontFeatures: tabular);

  /// Kickers and small labels, uppercase (spec v2.1 section 10, which says
  /// 10.5: at that size the thin mono strokes fail the pixel contrast check).
  static const TextStyle kicker = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontSize: 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 12 * 0.1,
    height: 1.4,
  );

  /// The bottom bar's labels: ordinary letters, as in Gym and Health.
  static final TextStyle navLabel = _ui(
    13,
    FontWeight.w600,
  ).copyWith(height: 18 / 13);

  static final TextStyle micro11 = TextStyle(
    fontFamily: ui,
    fontSize: 11,
    fontWeight: FontWeight.w500,
    letterSpacing: 11 * 0.08,
    height: 1.2,
  );

  /// A metric label on the run screen (CLIMB, HEART RATE, TARGET...): read at
  /// arm's length mid-run (founder, 10-Oct trail run), so well above
  /// [micro11]. Still far smaller than the 36 sp numbers it sits over.
  static final TextStyle runLabel = TextStyle(
    fontFamily: ui,
    fontSize: 17,
    fontWeight: FontWeight.w600,
    letterSpacing: 17 * 0.05,
    height: 1.15,
    fontFeatures: tabular,
  );

  static TextTheme textTheme(Color ink, Color inkSecondary) => TextTheme(
    displayLarge: display96.copyWith(color: ink),
    displayMedium: display64.copyWith(color: ink),
    displaySmall: display44.copyWith(color: ink),
    headlineMedium: title28.copyWith(color: ink),
    bodyLarge: body17.copyWith(color: ink),
    bodyMedium: body15.copyWith(color: ink),
    labelLarge: label13.copyWith(color: ink),
    labelSmall: micro11.copyWith(color: inkSecondary),
  );
}
