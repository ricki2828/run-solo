/// Health Supreme readiness brief, contract v1 (`readiness_brief_v1.json`).
/// STUB for the red commit: nothing parses yet.
library;

class HsBrief {
  const HsBrief({
    required this.asOf,
    required this.deriveVersion,
    this.recoveryPct,
    this.hrvMs,
    this.hrvDeltaPct,
    this.sleepMin,
    this.sleepDebtMin,
    this.strainToday,
    this.strainLo,
    this.strainHi,
    this.illnessWatch,
    this.maxHrUsed,
    this.restingHr,
  });

  final int asOf;
  final int deriveVersion;
  final int? recoveryPct;
  final double? hrvMs;
  final double? hrvDeltaPct;
  final int? sleepMin;
  final int? sleepDebtMin;
  final double? strainToday;
  final double? strainLo;
  final double? strainHi;
  final bool? illnessWatch;
  final int? maxHrUsed;
  final int? restingHr;
}

HsBrief? parseHsBrief(Map<Object?, Object?> reply) => null;

bool hsBriefStale(HsBrief b, DateTime now) => false;

abstract class HsBriefTransport {
  Future<Map<Object?, Object?>?> fetch();
}

class HsBriefReader {
  HsBriefReader({HsBriefTransport? transport, DateTime Function()? now});
  Future<HsBrief?> read() async => null;
}

String? hsReadinessLine(HsBrief b) => null;

bool hsBriefTakeItEasy(HsBrief b) => false;
