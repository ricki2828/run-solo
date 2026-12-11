import 'package:flutter/material.dart';

/// The shared Supreme design system (light, warm paper), Run's variant.
/// The app theme carries the [SupremeTheme] marker (see `ledgerTheme`), which
/// shared widgets read; Home and Progress also wrap in [SupremeSurface]. Fonts are not part of it yet.
abstract final class SupremePalette {
  static const Color bgCard = Color(0xFFFFFFFF);
  static const Color line200 = Color(0xFFE2DFD6);
  static const Color run = Color(0xFF2E6BE6);
  static const Color runSoft = Color(0xFFE6EEFE);
}

/// Radii from the system.
abstract final class SupremeShapes {
  static const double rMd = 20;
  static const double rLg = 28;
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
