import 'package:flutter/material.dart';

import '../model/week.dart';

/// Colours and text styles the host supplies, so each app can theme the
/// overlay later without touching it. Register it on the host's `ThemeData`
/// `extensions`. Without one, [OverlayTheme.of] derives a plain theme from
/// the surrounding `ThemeData`.
@immutable
class OverlayTheme extends ThemeExtension<OverlayTheme> {
  const OverlayTheme({
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.surface,
    required this.surfaceSunken,
    required this.hair,
    required this.accent,
    required this.onAccent,
    required this.todayRing,
    required this.kindRun,
    required this.kindGym,
    required this.kindRaceSim,
    required this.kindFixed,
    required this.kindRest,
    required this.habitGood,
    required this.habitMid,
    required this.habitBad,
    required this.number,
    required this.title,
    required this.body,
    required this.label,
    required this.micro,
  });

  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;

  /// The card ground and the chip ground.
  final Color surface;
  final Color surfaceSunken;
  final Color hair;

  /// A chosen chip.
  final Color accent;
  final Color onAccent;

  /// The ring round today in the week strip.
  final Color todayRing;

  /// One colour per slot kind. The host keeps these clear of its "best" and
  /// "faster" colours.
  final Color kindRun;
  final Color kindGym;
  final Color kindRaceSim;
  final Color kindFixed;
  final Color kindRest;

  /// Habit dots: a good answer, a middling one (a few drinks), a poor one.
  final Color habitGood;
  final Color habitMid;
  final Color habitBad;

  /// Big bold condensed numbers (Health Age).
  final TextStyle number;
  final TextStyle title;
  final TextStyle body;
  final TextStyle label;

  /// Small caps-style section labels.
  final TextStyle micro;

  Color kindColor(SlotKind k) => switch (k) {
    SlotKind.run => kindRun,
    SlotKind.gym => kindGym,
    SlotKind.raceSim => kindRaceSim,
    SlotKind.fixed => kindFixed,
    SlotKind.rest => kindRest,
    SlotKind.other => kindFixed,
  };

  /// The registered extension, or a plain theme from [Theme.of].
  static OverlayTheme of(BuildContext context) {
    final t = Theme.of(context);
    return t.extension<OverlayTheme>() ?? OverlayTheme.fallback(t);
  }

  /// A neutral theme from the ambient `ThemeData`.
  factory OverlayTheme.fallback(ThemeData t) {
    final c = t.colorScheme;
    final tt = t.textTheme;
    return OverlayTheme(
      ink: c.onSurface,
      inkSecondary: c.onSurfaceVariant,
      inkMuted: c.outline,
      surface: c.surface,
      surfaceSunken: c.surfaceContainerHighest,
      hair: c.outlineVariant,
      accent: c.primary,
      onAccent: c.onPrimary,
      todayRing: c.onSurface,
      kindRun: c.primary,
      kindGym: c.tertiary,
      kindRaceSim: c.secondary,
      kindFixed: c.outline,
      kindRest: c.outlineVariant,
      habitGood: c.onSurface,
      habitMid: c.outline,
      habitBad: c.error,
      number: (tt.displayMedium ?? const TextStyle(fontSize: 48)).copyWith(
        color: c.onSurface,
        fontWeight: FontWeight.w800,
      ),
      title: (tt.titleMedium ?? const TextStyle(fontSize: 17)).copyWith(
        color: c.onSurface,
        fontWeight: FontWeight.w700,
      ),
      body: (tt.bodyMedium ?? const TextStyle(fontSize: 15)).copyWith(
        color: c.onSurface,
      ),
      label: (tt.labelLarge ?? const TextStyle(fontSize: 13)).copyWith(
        color: c.onSurfaceVariant,
      ),
      micro: (tt.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
        color: c.onSurfaceVariant,
        letterSpacing: 0.9,
      ),
    );
  }

  @override
  OverlayTheme copyWith({
    Color? ink,
    Color? inkSecondary,
    Color? inkMuted,
    Color? surface,
    Color? surfaceSunken,
    Color? hair,
    Color? accent,
    Color? onAccent,
    Color? todayRing,
    Color? kindRun,
    Color? kindGym,
    Color? kindRaceSim,
    Color? kindFixed,
    Color? kindRest,
    Color? habitGood,
    Color? habitMid,
    Color? habitBad,
    TextStyle? number,
    TextStyle? title,
    TextStyle? body,
    TextStyle? label,
    TextStyle? micro,
  }) => OverlayTheme(
    ink: ink ?? this.ink,
    inkSecondary: inkSecondary ?? this.inkSecondary,
    inkMuted: inkMuted ?? this.inkMuted,
    surface: surface ?? this.surface,
    surfaceSunken: surfaceSunken ?? this.surfaceSunken,
    hair: hair ?? this.hair,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    todayRing: todayRing ?? this.todayRing,
    kindRun: kindRun ?? this.kindRun,
    kindGym: kindGym ?? this.kindGym,
    kindRaceSim: kindRaceSim ?? this.kindRaceSim,
    kindFixed: kindFixed ?? this.kindFixed,
    kindRest: kindRest ?? this.kindRest,
    habitGood: habitGood ?? this.habitGood,
    habitMid: habitMid ?? this.habitMid,
    habitBad: habitBad ?? this.habitBad,
    number: number ?? this.number,
    title: title ?? this.title,
    body: body ?? this.body,
    label: label ?? this.label,
    micro: micro ?? this.micro,
  );

  @override
  OverlayTheme lerp(ThemeExtension<OverlayTheme>? other, double t) {
    if (other is! OverlayTheme) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    TextStyle s(TextStyle a, TextStyle b) => TextStyle.lerp(a, b, t)!;
    return OverlayTheme(
      ink: c(ink, other.ink),
      inkSecondary: c(inkSecondary, other.inkSecondary),
      inkMuted: c(inkMuted, other.inkMuted),
      surface: c(surface, other.surface),
      surfaceSunken: c(surfaceSunken, other.surfaceSunken),
      hair: c(hair, other.hair),
      accent: c(accent, other.accent),
      onAccent: c(onAccent, other.onAccent),
      todayRing: c(todayRing, other.todayRing),
      kindRun: c(kindRun, other.kindRun),
      kindGym: c(kindGym, other.kindGym),
      kindRaceSim: c(kindRaceSim, other.kindRaceSim),
      kindFixed: c(kindFixed, other.kindFixed),
      kindRest: c(kindRest, other.kindRest),
      habitGood: c(habitGood, other.habitGood),
      habitMid: c(habitMid, other.habitMid),
      habitBad: c(habitBad, other.habitBad),
      number: s(number, other.number),
      title: s(title, other.title),
      body: s(body, other.body),
      label: s(label, other.label),
      micro: s(micro, other.micro),
    );
  }
}
