import 'package:flutter/material.dart';

/// The shared Supreme design system (light, warm paper), Run's variant.
/// The app theme carries the [SupremeTheme] marker (see `ledgerTheme`), which
/// shared widgets read; Home and Progress also wrap in [SupremeSurface]. Fonts are not part of it yet.
abstract final class SupremePalette {
  static const Color bgCard = Color(0xFFFFFFFF);
  static const Color line200 = Color(0xFFE2DFD6);
  static const Color run = Color(0xFF2E6BE6);
  static const Color runSoft = Color(0xFFE6EEFE);

  /// The recap's and the milestone's one dark beat: ground, its blue, its
  /// quiet bar, its muted text, and white on it (and on the blue button).
  static const Color beatGround = Color(0xFF111317);
  static const Color beatBlue = Color(0xFF7AA0FF);
  static const Color beatQuiet = Color(0xFF4A4640);
  static const Color beatMuted = Color(0xFFB4B2AC);
  static const Color beatWhite = Color(0xFFFFFFFF);
}

/// Radii from the system.
abstract final class SupremeShapes {
  static const double rSm = 12;
  static const double rMd = 20;
  static const double rLg = 28;
  static const double rPill = 999;
}

/// Marks a subtree as drawn in the system.
class SupremeTheme extends ThemeExtension<SupremeTheme> {
  const SupremeTheme({required this.accent, required this.accentSoft});
  final Color accent;
  final Color accentSoft;

  static const run = SupremeTheme(
    accent: SupremePalette.run,
    accentSoft: SupremePalette.runSoft,
  );

  static SupremeTheme? maybeOf(BuildContext context) =>
      Theme.of(context).extension<SupremeTheme>();

  /// The flat card's 1 dp stroke; null outside the system.
  static Border? cardBorder(BuildContext context) => maybeOf(context) == null
      ? null
      : Border.all(color: SupremePalette.line200);

  /// The system's pill; [otherwise] outside it (the dark live screen).
  static BorderRadius pill(BuildContext context, double otherwise) =>
      BorderRadius.circular(
        maybeOf(context) == null ? otherwise : SupremeShapes.rPill,
      );

  /// A flat card or choice tile's corners; [otherwise] outside the system.
  static BorderRadius card(BuildContext context, double otherwise) =>
      BorderRadius.circular(
        maybeOf(context) == null ? otherwise : SupremeShapes.rMd,
      );

  /// An unpicked tile's hairline; [otherwise] outside the system.
  static Color edge(BuildContext context, Color otherwise) =>
      maybeOf(context) == null ? otherwise : SupremePalette.line200;

  /// A choice tile's stroke: 2 picked, the system's 1 dp hairline at rest.
  /// Add `2 - width` to the padding so picking does not shift the content.
  static double edgeWidth(BuildContext context, {required bool picked}) =>
      picked || maybeOf(context) == null ? 2 : 1;

  /// A soft-tint hero's outline, as Home's.
  static ShapeBorder heroShape(BuildContext context, double otherwise) {
    final system = maybeOf(context) != null;
    return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(
        system ? SupremeShapes.rLg : otherwise,
      ),
      side: system
          ? BorderSide(color: SupremePalette.run.withValues(alpha: 0.18))
          : BorderSide.none,
    );
  }

  @override
  SupremeTheme copyWith({Color? accent, Color? accentSoft}) => SupremeTheme(
    accent: accent ?? this.accent,
    accentSoft: accentSoft ?? this.accentSoft,
  );

  @override
  SupremeTheme lerp(SupremeTheme? other, double t) => other == null
      ? this
      : SupremeTheme(
          accent: Color.lerp(accent, other.accent, t)!,
          accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
        );
}

/// Everything under [child] uses the system's card and hero looks.
class SupremeSurface extends StatelessWidget {
  const SupremeSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        extensions: [...theme.extensions.values, SupremeTheme.run],
      ),
      child: child,
    );
  }
}
