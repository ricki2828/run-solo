import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../platform/hs_brief.dart';
import '../state/history_store.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import 'section_card.dart';

/// Home: one plain line from the strap, "Recovered: resting HR normal" or
/// "Take it easy: resting HR up 6 bpm", against the runner's own 7-day
/// baseline. Hidden without enough strap runs. The (i) opens the numbers and
/// the research-based caveat. Reads index-row fields only.
class ReadinessLine extends StatelessWidget {
  const ReadinessLine({
    super.key,
    required this.runs,
    required this.now,
    this.brief,
  });

  /// Health Supreme's readiness brief when it is here and fresh; the line
  /// prefers it. Null: the strap-run line below, unchanged.
  final HsBrief? brief;

  /// Every run (any order); only those with a resting-HR reading count.
  final List<RunSummary> runs;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    // Stale is judged when it is shown, not only when it was read.
    final fresh = brief != null && !hsBriefStale(brief!, now)
        ? hsBriefForToday(brief!, now)
        : null;
    final hs = fresh == null ? null : hsReadinessLine(fresh);
    if (hs != null) return _hsLine(context, hs, hsBriefTakeItEasy(fresh!));
    final r = engine.Readiness.of([
      for (final run in runs)
        if (run.restingHrBpm != null && !run.missing)
          (date: run.start, bpm: run.restingHrBpm!),
    ], now: now);
    if (r == null) return const SizedBox.shrink();
    return _row(
      context,
      line: r.line,
      easy: r.takeItEasy,
      title: 'Resting heart rate',
      detail: r.detail,
    );
  }

  Widget _hsLine(BuildContext context, String line, bool easy) => _row(
    context,
    line: line,
    easy: easy,
    title: 'Recovery',
    detail:
        'From Health Supreme, as of its last update. Recovery, HRV and sleep '
        'are its numbers, not recomputed here. Rough guide, not a medical '
        'reading.',
  );

  Widget _row(
    BuildContext context, {
    required String line,
    required bool easy,
    required String title,
    required String detail,
  }) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.x16),
      child: SectionCard(
        padding: const EdgeInsets.only(left: Space.x16, right: Space.x4),
        child: Row(
          children: [
            LaneIcon(LaneIcons.heart, size: 16, color: t.hrZone),
            const SizedBox(width: Space.x8),
            Expanded(
              child: Text(
                line,
                key: const ValueKey('readiness-line'),
                style: RunSoloType.body15.copyWith(
                  color: easy ? t.semWarn : t.inkPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 48,
              height: 48,
              child: IconButton(
                key: const ValueKey('readiness-info'),
                tooltip: 'About this',
                icon: LaneIcon(LaneIcons.info, size: 20, color: t.inkSecondary),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: Text(title),
                    content: Text(detail),
                    actions: [
                      TextButton(
                        style: dialogButton(),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('OK'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
