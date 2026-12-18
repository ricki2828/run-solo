import '../model/run_file.dart';
import '../run_mode.dart';
import 'hr_zones.dart';
import 'true_pace.dart';

/// STUB for the red commit.
class EasyRunDrift {
  const EasyRunDrift._({this.driftPct, this.ef, required this.avgHr});
  final int? driftPct;
  final double? ef;
  final int avgHr;

  static EasyRunDrift? of(
    RunFile run,
    RunMode mode, {
    required int maxHr,
    required bool maxKnown,
    required HrZones zones,
    TruePaceFactors factors = TruePaceFactors.none,
  }) => null;
}
