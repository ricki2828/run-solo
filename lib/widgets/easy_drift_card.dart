import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/history_store.dart';
import '../state/max_hr.dart';
import '../theme/theme.dart';
import 'how_hard_card.dart';
import 'section_card.dart';

/// Drift and EF of a steady easy run ([engine.EasyRunDrift]), or null when the
/// run does not qualify.
engine.EasyRunDrift? easyDriftOf(
  RunDetail d,
  AppServices services, {
  engine.TruePaceFactors factors = engine.TruePaceFactors.none,
}) {
  if (d.summary.mode != RecordMode.free) return null;
  final max = services.maxHr;
  return engine.EasyRunDrift.of(
    d.run,
    runModeOf(d.summary.mode),
    maxHr: max.maxHr,
    maxKnown: max.source != MaxHrSource.fallback,
    zones: services.hrZones,
    factors: factors,
  );
}

/// A road free run of 20 minutes or more, with a real max HR, that is not a
/// hard effort: the runs where drift and EF could be shown. The card says
/// "n/a" for these when the figures cannot be had, and is absent otherwise.
bool easyDriftCandidate(RunDetail d, AppServices services) {
  final max = services.maxHr;
  return d.summary.mode == RecordMode.free &&
      !d.run.onTreadmill &&
      max.source != MaxHrSource.fallback &&
      d.run.elapsedMs >= engine.EasyRunDrift.minRunMs &&
      howHardOf(d, services) == null;
}

/// "21 min of steady running: drift 3%, EF 1.38". Two lines, so a narrow
/// screen never splits a figure.
String easyDriftLine(engine.EasyRunDrift e) =>
    'Drift ${e.driftPct}%\nEF ${e.ef.toStringAsFixed(2)} (${e.minutes} min at ${e.avgHr} bpm)';

/// Small card beside "How hard": heart-rate drift and efficiency of an easy
/// run. Absent for other runs; "n/a" when an easy-looking run lacks the
/// inputs (HR on most of it, a steady zone 1-2 effort). The figures are worked
/// out once per run, not on every rebuild.
class EasyDriftCard extends StatefulWidget {
  const EasyDriftCard({super.key, required this.detail, this.factors});

  final RunDetail detail;

  /// The run's hill and heat factors, so EF is a true speed.
  final engine.TruePaceFactors? factors;

  @override
  State<EasyDriftCard> createState() => _EasyDriftCardState();
}

class _EasyDriftCardState extends State<EasyDriftCard> {
  engine.EasyRunDrift? _result;
  bool _shown = false;

  // What the cached figures were worked out from.
  RunDetail? _for;
  engine.TruePaceFactors? _factors;
  int? _maxHr;
  MaxHrSource? _maxSource;
  engine.HrZones? _zones;

  /// Works the figures out again only when an input changed (the run, its
  /// factors, max HR or zones), not on every rebuild.
  void _sync(AppServices services) {
    final max = services.maxHr;
    final zones = services.hrZones;
    final factors = widget.factors ?? engine.TruePaceFactors.none;
    if (identical(_for, widget.detail) &&
        _factors == factors &&
        _maxHr == max.maxHr &&
        _maxSource == max.source &&
        _zones == zones) {
      return;
    }
    _for = widget.detail;
    _factors = factors;
    _maxHr = max.maxHr;
    _maxSource = max.source;
    _zones = zones;
    _result = easyDriftOf(widget.detail, services, factors: factors);
    _shown = _result != null || easyDriftCandidate(widget.detail, services);
  }

  @override
  Widget build(BuildContext context) {
    _sync(AppServices.of(context));
    final e = _result;
    if (!_shown) return const SizedBox.shrink();
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.x16),
      child: SectionCard(
        key: const ValueKey('easy-drift'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Easy run',
              style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x8),
            Text(
              e == null ? 'Drift and EF: n/a' : easyDriftLine(e),
              key: const ValueKey('easy-drift-line'),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x4),
            Text(
              e == null
                  ? 'Needs heart rate on most of a steady easy run.'
                  : 'Drift is how much less ground each beat bought in the '
                        'second half. EF is speed per beat, hills and heat '
                        'taken out; compare it with your own runs.',
              style: RunSoloType.label13.copyWith(color: t.inkSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
