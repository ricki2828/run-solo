import 'package:flutter/services.dart';

/// The five things a buzz can mean.
enum SupremeHaptic {
  /// A step or a select.
  tick,

  /// Something was logged.
  done,

  /// A line was crossed: rest over, rep done, a best.
  boundary,

  /// One of the last three seconds. The host's clock calls it once a second.
  countdown,

  /// Something is wrong.
  warning,
}

typedef SupremeHapticSink = void Function(SupremeHaptic haptic);

/// Every buzz in the kit goes through [sink]: an app turns haptics off with
/// `SupremeHaptics.sink = SupremeHaptics.silent`, and a test records them.
abstract final class SupremeHaptics {
  static SupremeHapticSink sink = phone;

  static void play(SupremeHaptic haptic) => sink(haptic);

  static void tick() => play(SupremeHaptic.tick);
  static void done() => play(SupremeHaptic.done);
  static void boundary() => play(SupremeHaptic.boundary);
  static void countdown() => play(SupremeHaptic.countdown);
  static void warning() => play(SupremeHaptic.warning);

  /// The phone's own motor.
  static void phone(SupremeHaptic haptic) {
    switch (haptic) {
      case SupremeHaptic.tick:
      case SupremeHaptic.countdown:
        HapticFeedback.selectionClick();
      case SupremeHaptic.done:
        HapticFeedback.mediumImpact();
      case SupremeHaptic.boundary:
        HapticFeedback.heavyImpact();
      case SupremeHaptic.warning:
        HapticFeedback.vibrate();
    }
  }

  static void silent(SupremeHaptic haptic) {}
}
