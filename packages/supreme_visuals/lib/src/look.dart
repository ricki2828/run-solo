import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

/// The colours and text styles the host app gives the visuals, so the kit
/// holds no colour of its own (each app keeps its literals in its theme).
/// Data colours (zones, lanes, muscles, run types) are not here: they come
/// with the data. Register on `ThemeData.extensions`, or pass to a visual's
/// `look`; without either, [VisualLook.of] derives one from the colour
/// scheme.
@immutable
class VisualLook extends ThemeExtension<VisualLook> {
  const VisualLook({
    required this.ink,
    required this.inkMuted,
    required this.rail,
    required this.surface,
    required this.accent,
    required this.ghost,
    required this.up,
    required this.upSoft,
    required this.down,
    required this.downSoft,
    required this.neutralSoft,
    required this.label,
    required this.value,
  });

  /// The runner's own mark: the YOU bar, outlines, the dot on a band.
  final Color ink;

  /// Captions beside a visual.
  final Color inkMuted;

  /// Tracks, empty rails and quiet bars.
  final Color rail;

  /// What the visual sits on (the ring round a dot).
  final Color surface;

  /// Now: the active column, the Now bar, a band.
  final Color accent;

  /// Then: the previous best, an earlier estimate.
  final Color ghost;

  /// Better than usual (text, fill).
  final Color up;
  final Color upSoft;

  /// Worse than usual (text, fill).
  final Color down;
  final Color downSoft;

  /// A delta that is neither (Week 1, about usual).
  final Color neutralSoft;

  /// Small capitals beside a visual ("USUAL 26.0").
  final TextStyle label;

  /// Figures in a chip (tabular).
  final TextStyle value;

  static VisualLook of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<VisualLook>() ?? VisualLook.fallback(theme);
  }

  /// From the colour scheme alone, for a host that registers nothing.
  factory VisualLook.fallback(ThemeData theme) {
    final s = theme.colorScheme;
    final small = theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11);
    return VisualLook(
      ink: s.onSurface,
      inkMuted: s.onSurfaceVariant,
      rail: s.surfaceContainerHighest,
      surface: s.surface,
      accent: s.primary,
      ghost: s.outline,
      up: s.tertiary,
      upSoft: s.tertiaryContainer,
      down: s.error,
      downSoft: s.errorContainer,
      neutralSoft: s.surfaceContainerHigh,
      label: small.copyWith(color: s.onSurfaceVariant),
      value: (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 13))
          .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }

  @override
  VisualLook copyWith({
    Color? ink,
    Color? inkMuted,
    Color? rail,
    Color? surface,
    Color? accent,
    Color? ghost,
    Color? up,
    Color? upSoft,
    Color? down,
    Color? downSoft,
    Color? neutralSoft,
    TextStyle? label,
    TextStyle? value,
  }) => VisualLook(
    ink: ink ?? this.ink,
    inkMuted: inkMuted ?? this.inkMuted,
    rail: rail ?? this.rail,
    surface: surface ?? this.surface,
    accent: accent ?? this.accent,
    ghost: ghost ?? this.ghost,
    up: up ?? this.up,
    upSoft: upSoft ?? this.upSoft,
    down: down ?? this.down,
    downSoft: downSoft ?? this.downSoft,
    neutralSoft: neutralSoft ?? this.neutralSoft,
    label: label ?? this.label,
    value: value ?? this.value,
  );

  List<Object> get _fields => [
    ink, inkMuted, rail, surface, accent, ghost, up, upSoft, down, //
    downSoft, neutralSoft, label, value,
  ];

  /// By value, so a painter given an equal look does not repaint.
  @override
  bool operator ==(Object other) =>
      other is VisualLook && listEquals(other._fields, _fields);

  @override
  int get hashCode => Object.hashAll(_fields);

  @override
  VisualLook lerp(VisualLook? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return VisualLook(
      ink: c(ink, other.ink),
      inkMuted: c(inkMuted, other.inkMuted),
      rail: c(rail, other.rail),
      surface: c(surface, other.surface),
      accent: c(accent, other.accent),
      ghost: c(ghost, other.ghost),
      up: c(up, other.up),
      upSoft: c(upSoft, other.upSoft),
      down: c(down, other.down),
      downSoft: c(downSoft, other.downSoft),
      neutralSoft: c(neutralSoft, other.neutralSoft),
      label: TextStyle.lerp(label, other.label, t)!,
      value: TextStyle.lerp(value, other.value, t)!,
    );
  }
}

/// Text laid out for painting at the host's text scale.
TextPainter paintText(String text, TextStyle style, TextScaler scaler) =>
    TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();

double lerpD(double a, double b, double t) => lerpDouble(a, b, t)!;
