import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

/// The colours and text styles the host app gives the pieces: the kit holds
/// none of its own. Pass it as a piece's `look`, or register it on
/// `ThemeData.extensions`.
@immutable
class KitLook extends ThemeExtension<KitLook> {
  const KitLook({
    required this.ink,
    required this.inkMuted,
    required this.inkQuiet,
    required this.ground,
    required this.surface,
    required this.hero,
    required this.onInk,
    required this.accent,
    required this.onAccent,
    required this.lapOuter,
    required this.lapInner,
    required this.quietFill,
    required this.rail,
    required this.toggleOff,
    required this.zones,
    required this.glint,
    required this.display,
    required this.body,
  });

  /// Words, numbers, lanes at rest.
  final Color ink;
  final Color inkMuted;

  /// A tab that is not selected.
  final Color inkQuiet;

  /// The page.
  final Color ground;

  /// The card a piece draws for itself.
  final Color surface;

  /// The card a live set sits on.
  final Color hero;

  /// On an ink fill: the DONE word, a stepper's sign, a logged set's check.
  final Color onInk;

  /// Selected and on.
  final Color accent;
  final Color onAccent;

  /// The two lanes that run round a button; the outer one is also the lit
  /// lane of a logged set's check.
  final Color lapOuter;
  final Color lapInner;

  /// An earlier set's pip.
  final Color quietFill;

  /// Under the drain lanes.
  final Color rail;
  final Color toggleOff;

  /// Zones 1 to 5.
  final List<Color> zones;

  /// The one line above the five on a best.
  final Color glint;

  /// Numbers and headings, and sentences: family, weight and height. The
  /// pieces set size and colour.
  final TextStyle display;
  final TextStyle body;

  static KitLook of(BuildContext context) {
    final look = Theme.of(context).extension<KitLook>();
    assert(look != null, 'Pass a KitLook, or register one on ThemeData');
    return look!;
  }

  TextStyle displayAt(double size, [Color? color]) =>
      display.copyWith(fontSize: size, color: color ?? ink);

  /// [line] is the line height in pixels, as designs give it.
  TextStyle bodyAt(
    double size,
    double line, {
    Color? color,
    FontWeight weight = FontWeight.w500,
  }) => body.copyWith(
    fontSize: size,
    height: line / size,
    fontWeight: weight,
    color: color ?? ink,
  );

  @override
  KitLook copyWith({
    Color? ink,
    Color? inkMuted,
    Color? inkQuiet,
    Color? ground,
    Color? surface,
    Color? hero,
    Color? onInk,
    Color? accent,
    Color? onAccent,
    Color? lapOuter,
    Color? lapInner,
    Color? quietFill,
    Color? rail,
    Color? toggleOff,
    List<Color>? zones,
    Color? glint,
    TextStyle? display,
    TextStyle? body,
  }) => KitLook(
    ink: ink ?? this.ink,
    inkMuted: inkMuted ?? this.inkMuted,
    inkQuiet: inkQuiet ?? this.inkQuiet,
    ground: ground ?? this.ground,
    surface: surface ?? this.surface,
    hero: hero ?? this.hero,
    onInk: onInk ?? this.onInk,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    lapOuter: lapOuter ?? this.lapOuter,
    lapInner: lapInner ?? this.lapInner,
    quietFill: quietFill ?? this.quietFill,
    rail: rail ?? this.rail,
    toggleOff: toggleOff ?? this.toggleOff,
    zones: zones ?? this.zones,
    glint: glint ?? this.glint,
    display: display ?? this.display,
    body: body ?? this.body,
  );

  List<Object> get _fields => [
    ink, inkMuted, inkQuiet, surface, onInk, accent, onAccent, lapOuter, //
    lapInner, quietFill, rail, toggleOff, ground, hero, glint, display, body,
  ];

  @override
  bool operator ==(Object other) =>
      other is KitLook &&
      listEquals(other._fields, _fields) &&
      listEquals(other.zones, zones);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(_fields), Object.hashAll(zones));

  /// A theme change lands whole.
  @override
  KitLook lerp(KitLook? other, double t) =>
      t < 0.5 || other == null ? this : other;
}
