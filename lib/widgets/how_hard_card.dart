import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/routes.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/history_store.dart';
import '../state/max_hr.dart';
import '../theme/theme.dart';
import 'section_card.dart';

/// The panel's figures for [d] from the runner's own settings, or null when
/// it is not a test or a hard effort ([engine.HowHard]).
engine.HowHard? howHardOf(RunDetail d, AppServices services) {
  // A test with no result (paused, cut short) is not shown as a test.
  if (d.summary.mode == RecordMode.cooper &&
      d.analysis.cooper?.invalid != null) {
    return null;
  }
  final max = services.maxHr;
  return engine.HowHard.of(
    d.run,
    runModeOf(d.summary.mode),
    maxHr: max.maxHr,
    maxKnown: max.source != MaxHrSource.fallback,
    zones: services.hrZones,
    restingHr: services.settings.settings.restingHr,
  );
}

String _minutes(int seconds) =>
    seconds < 60 ? '$seconds s' : '${(seconds / 60).round()} min';

/// Two lines, so a narrow screen never breaks one figure in two: the share
/// and drift, then the zones with any time in them.
String howHardLine(engine.HowHard h) {
  final share = [
    '${h.percent}% of ${h.ofReserve ? 'heart rate reserve' : 'max HR'}',
    if (h.driftPct case final d?) 'drift $d%',
  ].join(' · ');
  final zones = [
    if (h.z4Seconds > 0) 'Z4 ${_minutes(h.z4Seconds)}',
    if (h.z5Seconds > 0) 'Z5 ${_minutes(h.z5Seconds)}',
  ].join(' · ');
  return '$share\n${zones.isEmpty ? 'No time in Z4 or Z5' : zones}';
}

/// "How hard": beside a 12-minute test or a hard effort.
class HowHardCard extends StatelessWidget {
  const HowHardCard({
    super.key,
    required this.detail,
    this.padding = const EdgeInsets.only(bottom: Space.x16),
  });
  final RunDetail detail;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final h = howHardOf(detail, services);
    if (h == null) return const SizedBox.shrink();
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final max = services.maxHr;
    final fallback = max.source == MaxHrSource.fallback;
    return Padding(
      padding: padding,
      child: SectionCard(
        key: const ValueKey('how-hard'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              h.isTest ? 'How hard the 12 minutes were' : 'How hard',
              style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x8),
            Text(
              howHardLine(h),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
            const SizedBox(height: Space.x4),
            InkWell(
              onTap: () => Navigator.of(context).pushNamed(Routes.settings),
              child: Text(
                fallback
                    ? 'Max HR ${max.maxHr} is a default. Set yours'
                    : 'From this run\'s heart rate, max ${max.maxHr}.'
                          '${h.ofReserve ? '' : ' Add resting HR for reserve.'}'
                          // The share is capped at 100: a max set too low.
                          '${h.percent >= 100 ? ' Your max HR may be set too low.' : ''}',
                style: RunSoloType.label13.copyWith(color: t.inkSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
