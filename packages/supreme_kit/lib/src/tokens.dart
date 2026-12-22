import 'package:flutter/animation.dart';

/// The kit's one set of timings (PHASE2.md, approved 22-Dec-2026).
abstract final class SupremeMotion {
  static const Duration tap = Duration(milliseconds: 80);
  static const Duration quick = Duration(milliseconds: 160);
  static const Duration base = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 400);
  static const Duration reveal = Duration(milliseconds: 520);
  static const Duration moment = Duration(milliseconds: 1400);

  /// A lane drawing on from its start.
  static const Duration drawOn = Duration(milliseconds: 320);

  /// The inner lane starts this long after the outer one.
  static const Duration laneGap = Duration(milliseconds: 60);

  /// One zone lane starts this long after the lane above it.
  static const Duration zoneGap = Duration(milliseconds: 40);

  static const Curve standard = Cubic(0.2, 0, 0, 1);
  static const Curve emphasized = Cubic(0.05, 0.7, 0.1, 1);
  static const Curve exit = Cubic(0.3, 0, 1, 1);
}

/// Where a move that starts at [delay] and lasts [length] is when the clock
/// reads [ms] (all milliseconds): 0 before it, 1 after it, [curve] between.
double phase(
  double ms,
  double delay,
  double length, [
  Curve curve = SupremeMotion.emphasized,
]) => curve.transform(((ms - delay) / length).clamp(0.0, 1.0));
