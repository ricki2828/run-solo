/// What Health Supreme worked out after the run (`session_synthesis_v1`), on
/// the verdict screen: only what is there. While Health Supreme may still send
/// more (`final` false) a missing figure reads "settling" in a calm muted
/// style, with no spinner; once it is final a missing figure is just left out.
/// The strain itself is the strain chip's (it follows the later of the strain
/// and synthesis records).
library;

import 'package:flutter/material.dart';

import '../app/services.dart';
import '../state/session_synthesis_store.dart';
import '../theme/theme.dart';
import 'strain_chip.dart';

/// The word shown for a figure Health Supreme has not sent yet.
const String kSettling = 'settling';

/// One line of the post-run block: a [label] and its [value]. [settling]
/// means the value is the placeholder.
class SynthesisRow {
  const SynthesisRow(this.key, this.label, this.value, {this.settling = false});
  final String key;
  final String label;
  final String value;
  final bool settling;
}

/// A zone's seconds as whole minutes; under 30 s reads 0.
String _zoneMin(int sec) => sec < 30 ? '0' : '${(sec / 60).round()}';

/// The rows for [r], in reading order. An absent figure is a "settling" row
/// while [SynthesisRecord.isFinal] is false and no row at all once it is true;
/// an absent figure is never shown as 0.
List<SynthesisRow> synthesisRows(SynthesisRecord r) {
  final out = <SynthesisRow>[];
  void row(String key, String label, String? value) {
    if (value != null) {
      out.add(SynthesisRow(key, label, value));
    } else if (!r.isFinal) {
      out.add(SynthesisRow(key, label, kSettling, settling: true));
    }
  }

  final hr = r.avgHr == null && r.maxHr == null
      ? null
      : [
          if (r.avgHr != null) 'avg ${r.avgHr}',
          if (r.maxHr != null) 'max ${r.maxHr}',
        ].join(' · ');
  row('hr', 'heart rate', hr);
  final z = r.zoneS;
  row(
    'zones',
    'time in zones (min)',
    z == null
        ? null
        : [for (var i = 0; i < 5; i++) 'Z${i + 1} ${_zoneMin(z[i])}']
              .join(' · '),
  );
  row(
    'hrr',
    'recovery after 60 s',
    r.hrr60Bpm == null ? null : '${r.hrr60Bpm} bpm',
  );
  row(
    'eta',
    'back to baseline',
    r.recoveryEtaH == null ? null : 'about ${r.recoveryEtaH} h',
  );
  return out;
}

/// The post-run lines under the verdict's strain chip. Nothing (no spacer)
/// when Health Supreme has sent no synthesis, or when it is final and holds no
/// extra figure.
class SynthesisVerdictLines extends StatelessWidget {
  const SynthesisVerdictLines({super.key, required this.runId, this.ink});
  final String runId;

  /// One colour for every row when it sits on a coloured field (the run detail's teal header); null reads the
  /// theme's ink on a card or the page.
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final store = AppServices.of(context).sessionSynthesis;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final r = store.of(runId);
        if (r == null) return const SizedBox.shrink();
        final rows = synthesisRows(r);
        if (rows.isEmpty) return const SizedBox.shrink();
        final t = Theme.of(context).extension<RunSoloTokens>()!;
        return Padding(
          padding: const EdgeInsets.only(top: Space.x8),
          child: Column(
            key: const ValueKey('verdict-synthesis'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.only(top: Space.x4),
                  child: Semantics(
                    label: '${row.label}: ${row.value}',
                    child: ExcludeSemantics(
                      // A Wrap, not a Row: at a large text scale the value drops under its label.
                      child: Wrap(
                        key: ValueKey('synthesis-${row.key}'),
                        spacing: Space.x8,
                        runSpacing: Space.x4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            row.label,
                            style: RunSoloType.label13.copyWith(
                              color: ink ?? t.inkSecondary,
                            ),
                          ),
                          Text(
                            row.value,
                            style: RunSoloType.label13.copyWith(
                              color:
                                  ink ??
                                  (row.settling ? t.inkMuted : t.inkPrimary),
                              fontWeight: row.settling
                                  ? FontWeight.w400
                                  : FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Everything Health Supreme worked out for a run, in one place: the strain chip and the post-run lines, on the 4x4,
/// goal and trail verdicts (all on a card or the page). The run detail and the Free/Laps/Treadmill summary show the
/// strain in their teal header tile and use [SynthesisVerdictLines] with the header ink.
class HsPostRunLines extends StatelessWidget {
  const HsPostRunLines({super.key, required this.runId});
  final String runId;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      StrainVerdictLine(runId: runId),
      SynthesisVerdictLines(runId: runId),
    ],
  );
}
