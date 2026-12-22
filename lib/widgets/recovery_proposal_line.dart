import 'package:flutter/material.dart';

import '../platform/hs_brief.dart';
import '../theme/theme.dart';

/// Start, before a run: when Health Supreme says recovery is low (under 40 %)
/// or its illness watch is on, one line proposes an easy run. It only
/// proposes: the plan is never changed unless the runner taps [onEasy].
/// Nothing for a missing, stale or unremarkable brief.
class RecoveryProposalLine extends StatelessWidget {
  const RecoveryProposalLine({
    super.key,
    required this.brief,
    this.onEasy,
    this.now,
  });

  /// The clock for the 18 h staleness check and for leaving out yesterday's
  /// figures; null skips both.
  final DateTime? now;

  final HsBrief? brief;

  /// The runner's tap on "Make it easy"; null hides the button (the pick is
  /// already a plain free run).
  final VoidCallback? onEasy;

  /// The proposal text, or null when there is nothing to propose.
  static String? textFor(HsBrief? b) {
    if (b == null || !hsBriefTakeItEasy(b)) return null;
    final rec = b.recoveryPct;
    final why = b.illnessWatch == true
        ? 'Illness watch is on'
        : 'Recovery is $rec%';
    return '$why. An easy run suits today.';
  }

  @override
  Widget build(BuildContext context) {
    var b = brief;
    if (b != null && now != null) {
      b = hsBriefStale(b, now!) ? null : hsBriefForToday(b, now!);
    }
    final text = textFor(b);
    if (text == null) return const SizedBox.shrink();
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Padding(
      padding: const EdgeInsets.only(top: Space.x16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              key: const ValueKey('recovery-proposal'),
              style: RunSoloType.body15.copyWith(color: t.semWarn),
            ),
          ),
          if (onEasy != null)
            TextButton(
              key: const ValueKey('recovery-proposal-easy'),
              onPressed: onEasy,
              child: const Text('Make it easy'),
            ),
        ],
      ),
    );
  }
}
