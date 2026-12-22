/// The strain Health Supreme scored for a run, from band heart rate.
///
/// Hidden when there is no value: no placeholder, no spacer. A value under
/// 95 % band cover reads `~11.4`. Run never works a strain out itself.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app/services.dart';
import '../platform/deep_links.dart';
import '../platform/health_app.dart';
import '../state/session_strain_store.dart';
import '../theme/theme.dart';

/// `11.4`, or `~11.4` when under 95 % of the run had band HR.
String strainText(StrainRecord r) =>
    '${r.covered < 0.95 ? '~' : ''}${_one(r.strain)}';

/// One decimal, and never "-0.0".
String _one(double v) => (v == 0 ? 0.0 : v).toStringAsFixed(1);

/// What a screen reader says: "Strain 11.4", "Strain about 11.4".
String strainSpoken(StrainRecord r) =>
    'Strain ${r.covered < 0.95 ? 'about ' : ''}${_one(r.strain)}';

/// A run is "waiting for band" when it has no value, Health Supreme is on the
/// phone, and the run ended less than 24 h ago.
bool strainWaiting({
  required StrainRecord? record,
  required bool hsInstalled,
  required DateTime runEnd,
  required DateTime now,
}) {
  if (record != null || !hsInstalled) return false;
  final age = now.difference(runEnd);
  return !age.isNegative && age < const Duration(hours: 24);
}

/// `11.4 strain`, small. [ink] overrides the colours on a coloured field.
class StrainChip extends StatelessWidget {
  const StrainChip({super.key, required this.record, this.ink});
  final StrainRecord? record;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final r = record;
    if (r == null) return const SizedBox.shrink();
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      label: strainSpoken(r),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              strainText(r),
              style: RunSoloType.label13.copyWith(
                color: ink ?? t.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: Space.x4),
            Text(
              'strain',
              style: RunSoloType.label13.copyWith(color: ink ?? t.inkSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// [child] (a run's strain) opens that run in Health Supreme, where the number
/// came from. At least 48 dp tall; reads as a button. Without Health Supreme on
/// the phone it is only the number.
class OpenRunInHealth extends StatefulWidget {
  const OpenRunInHealth({
    super.key,
    required this.runId,
    required this.record,
    required this.child,
  });
  final String runId;
  final StrainRecord record;
  final Widget child;

  @override
  State<OpenRunInHealth> createState() => _OpenRunInHealthState();
}

class _OpenRunInHealthState extends State<OpenRunInHealth> {
  bool _installed = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      HealthApp.installed().then((v) {
        if (mounted && v) setState(() => _installed = true);
      }),
    );
  }

  void _open() =>
      unawaited(HealthApp.openLink(healthSessionLink(widget.runId)));

  @override
  Widget build(BuildContext context) {
    final spoken = strainSpoken(widget.record);
    return Semantics(
      button: _installed,
      container: true,
      excludeSemantics: true,
      onTap: _installed ? _open : null,
      label: _installed ? '$spoken. Opens Health Supreme' : spoken,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _installed ? _open : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Align(
            // The bottom: the run detail's tiles share one bottom edge.
            alignment: Alignment.bottomLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Muted "strain: waiting for band" under a fresh run's header: only while
/// Health Supreme is installed and the run ended under 24 h ago. The caller
/// shows it only when the run has no value.
class StrainWaitingNote extends StatefulWidget {
  const StrainWaitingNote({
    super.key,
    required this.runEnd,
    required this.now,
    this.installed = HealthApp.installed,
    this.ink,
  });
  final DateTime runEnd;
  final DateTime now;
  final Future<bool> Function() installed;
  final Color? ink;

  @override
  State<StrainWaitingNote> createState() => _StrainWaitingNoteState();
}

class _StrainWaitingNoteState extends State<StrainWaitingNote>
    with WidgetsBindingObserver {
  late Future<bool> _installed = widget.installed();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Health Supreme may have been installed (or removed) while away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() => _installed = widget.installed());
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return FutureBuilder<bool>(
      future: _installed,
      builder: (context, snap) {
        if (!strainWaiting(
          record: null,
          hsInstalled: snap.data == true,
          runEnd: widget.runEnd,
          now: widget.now,
        )) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: Space.x8),
          child: Text(
            'strain: waiting for band',
            style: RunSoloType.label13.copyWith(
              color: widget.ink ?? t.inkMuted,
            ),
          ),
        );
      },
    );
  }
}

/// The post-run screen's line: the chip, under the verdict's lines. Nothing
/// (no spacer) when Health Supreme has not scored the run.
class StrainVerdictLine extends StatelessWidget {
  const StrainVerdictLine({super.key, required this.runId});
  final String runId;

  @override
  Widget build(BuildContext context) {
    final store = AppServices.of(context).sessionStrain;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final r = store.of(runId);
        if (r == null) return const SizedBox.shrink();
        // The tap area's own height is the space above it.
        return Align(
          alignment: Alignment.centerLeft,
          child: OpenRunInHealth(
            runId: runId,
            record: r,
            child: StrainChip(key: const ValueKey('verdict-strain'), record: r),
          ),
        );
      },
    );
  }
}
