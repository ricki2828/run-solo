import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../theme/theme.dart';
import 'recent_bars_chart.dart';

/// Your runs on one trail as [RecentBarsChart] bars: faster is taller, the
/// best run dashed. Times are heat-adjusted pace over the trail's distance, so
/// a shorter run is not a faster one. The one chart the run detail section and
/// the trail board share.
class TrailRunsChart extends StatelessWidget {
  const TrailRunsChart({
    super.key,
    required this.group,
    this.chartKey,
    this.showValues = true,
    this.actual = false,
  });
  final engine.TrailGroup group;
  final Key? chartKey;

  /// The values list under the bars; off where the screen has its own table.
  final bool showValues;

  /// Heat left in (the trail board's switch).
  final bool actual;

  @override
  Widget build(BuildContext context) {
    double secs(engine.TrailRunFacts r) =>
        group.timeMs(r, actual: actual) / 1000;
    final best = group.bestBy(actual: actual);
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return RecentBarsChart(
      key: chartKey,
      barColor: t.typeTrail,
      points: [
        for (final r in group.runs) BarPoint(date: r.start, value: secs(r)),
      ],
      lowerIsBetter: true,
      format: (v) => Fmt.clock((v * 1000).round()),
      direction: 'Faster is taller',
      emptyTitle: 'Two runs on this trail draw the first chart.',
      best: secs(best),
      roundTo: 10,
      // The y-span covers at least 30 s/km over the trail's distance, so a
      // couple of minutes on a long trail never reads as a huge gap.
      minSpan: 30 * group.refDistanceM / 1000,
      showValues: showValues,
      caption: 'Time on ${group.name}',
    );
  }
}
