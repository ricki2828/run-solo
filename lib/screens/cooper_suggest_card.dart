import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/history_store.dart';
import '../theme/theme.dart';

/// Whether [d] may be a 12-minute test the runner has not been asked about:
/// the test it would be, or null ([engine.CooperRetag]).
engine.CooperResult? cooperCandidate(RunDetail d, Set<String> answered) =>
    answered.contains(d.run.id) || d.summary.mode != RecordMode.free
    ? null
    : engine.CooperRetag.candidate(d.run, d.analysis, d.sidecar);

/// What saying Yes would do to the VO2 number: the newest qualifying result
/// wins, so a retro-tag can leave it alone or lower it. Said before Yes.
String cooperEffectLine({
  required engine.CooperResult test,
  required DateTime localStart,
  required String distance,
  required engine.FitnessHero? hero,
}) {
  final vo2 = (test.vo2Adjusted ?? test.estimate!.vo2).round();
  if (hero != null && hero.asOf.isAfter(localStart)) {
    return 'It joins your test history. Your VO2 max stays as it is '
        '(set by a newer run).';
  }
  if (hero != null && vo2 < hero.vo2.round()) {
    return 'Your VO2 max would go from ${hero.vo2.round()} to $vo2.';
  }
  return 'It would count as VO2 max $vo2 '
      '($distance, ${Fmt.dayMonth(localStart)}).';
}

Future<void> _remember(BuildContext context, String runId) =>
    AppServices.of(context).settings.update(
      (s) => s.copyWith(cooperAnswered: {...s.cooperAnswered, runId}),
    );

/// "Was this a 12-minute test?" on a Free run of 12 to 13.5 minutes. Yes
/// re-tags it (a run-type override on its sidecar); No is remembered and the
/// run is never asked about again. A re-tagged run offers "Not a test".
class CooperSuggestCard extends StatefulWidget {
  const CooperSuggestCard({
    super.key,
    required this.detail,
    required this.onSaved,
    this.padding = EdgeInsets.zero,
  });
  final RunDetail detail;

  /// The run was re-tagged: the caller reloads it under its new type.
  final VoidCallback onSaved;
  final EdgeInsets padding;

  @override
  State<CooperSuggestCard> createState() => _CooperSuggestCardState();
}

class _CooperSuggestCardState extends State<CooperSuggestCard> {
  bool _hidden = false;
  bool _busy = false;
  bool _failed = false;
  Future<void>? _prepared;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prepared ??= AppServices.of(context).live?.prepare();
  }

  Future<void> _setMode(RecordMode? mode) async {
    final services = AppServices.of(context);
    setState(() {
      _busy = true;
      _failed = false;
    });
    final id = widget.detail.run.id;
    Future<void> remember() => services.settings.update(
      (s) => s.copyWith(cooperAnswered: {...s.cooperAnswered, id}),
    );
    try {
      // "Not a test" is remembered first, so the question never flashes back.
      // A Yes only once it is saved: a failed one must be asked again.
      if (mode == null) await remember();
      await services.history.setOverride(id, mode);
      if (mode != null) await remember();
    } catch (e) {
      debugPrint('test re-tag failed ($e)');
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    widget.onSaved();
  }

  Future<void> _no() async {
    setState(() => _hidden = true);
    try {
      await _remember(context, widget.detail.run.id);
    } catch (e) {
      debugPrint('test answer not saved ($e)');
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final d = widget.detail;
    final tagged =
        d.run.mode == engine.RunMode.free &&
        d.sidecar.runTypeOverride == engine.RunMode.cooper;
    if (tagged) {
      return Padding(
        padding: widget.padding,
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('cooper-undo'),
            onPressed: _busy ? null : () => _setMode(null),
            child: const Text('Not a test'),
          ),
        ),
      );
    }
    final test = cooperCandidate(d, services.settings.settings.cooperAnswered);
    if (_hidden || test == null) return const SizedBox.shrink();
    return FutureBuilder<void>(
      future: _prepared,
      builder: (context, snap) {
        // The effect line needs the current number: wait for it.
        if (_prepared != null && snap.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: widget.padding,
          child: Container(
            key: const ValueKey('cooper-suggest'),
            width: double.infinity,
            padding: const EdgeInsets.all(Space.cardPadding),
            decoration: BoxDecoration(
              color: t.bgRaised,
              borderRadius: BorderRadius.circular(Radii.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Was this a 12-minute test?',
                  style: RunSoloType.heading19.copyWith(color: t.inkPrimary),
                ),
                const SizedBox(height: Space.x8),
                Text(
                  'Only if you ran flat out for the first 12 minutes from the '
                  'start of this recording, no warm-up.',
                  style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                ),
                const SizedBox(height: Space.x8),
                Text(
                  cooperEffectLine(
                    test: test,
                    localStart: d.summary.localStart,
                    distance: Fmt.distance(
                      test.testDistanceM,
                      services.settings.settings.units,
                    ),
                    hero: services.live?.vo2Hero(),
                  ),
                  key: const ValueKey('cooper-effect'),
                  style: RunSoloType.label13.copyWith(color: t.inkSecondary),
                ),
                if (_failed) ...[
                  const SizedBox(height: Space.x4),
                  Text(
                    'Could not save that. Try again.',
                    style: RunSoloType.label13.copyWith(color: t.semWarn),
                  ),
                ],
                const SizedBox(height: Space.x12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('cooper-yes'),
                        onPressed: _busy
                            ? null
                            : () => _setMode(RecordMode.cooper),
                        child: const Text('YES, COUNT IT'),
                      ),
                    ),
                    const SizedBox(width: Space.x12),
                    Expanded(
                      child: TextButton(
                        key: const ValueKey('cooper-no'),
                        onPressed: _busy ? null : _no,
                        child: const Text('NO'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Home: "18 Oct looks like a 12-minute test. Check it", for the newest run
/// still unanswered. Loads at most three candidate files.
class CooperHomeLine extends StatefulWidget {
  const CooperHomeLine({super.key, required this.runs, required this.onOpen});
  final List<RunSummary> runs;
  final ValueChanged<RunSummary> onOpen;

  @override
  State<CooperHomeLine> createState() => _CooperHomeLineState();
}

class _CooperHomeLineState extends State<CooperHomeLine> {
  String? _key;
  Future<RunSummary?>? _found;

  Future<RunSummary?> _find(List<RunSummary> possible) async {
    final history = AppServices.of(context).history;
    for (final r in possible) {
      try {
        final d = await history.load(r.id);
        if (d != null && cooperCandidate(d, const {}) != null) return r;
      } catch (e) {
        debugPrint('test check skipped ${r.id} ($e)');
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final answered = AppServices.of(context).settings.settings.cooperAnswered;
    final possible = [
      for (final r in widget.runs)
        if (r.mode == RecordMode.free &&
            !r.missing &&
            !answered.contains(r.id) &&
            engine.CooperRetag.lengthFits(r.durationMs))
          r,
    ].take(3).toList();
    if (possible.isEmpty) return const SizedBox.shrink();
    final key = possible.map((r) => r.id).join(',');
    if (key != _key) {
      _key = key;
      _found = _find(possible);
    }
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return FutureBuilder<RunSummary?>(
      future: _found,
      builder: (context, snap) {
        final run = snap.data;
        if (run == null || answered.contains(run.id)) {
          return const SizedBox.shrink();
        }
        return InkWell(
          key: const ValueKey('cooper-home-line'),
          onTap: () => widget.onOpen(run),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${Fmt.dayMonth(run.localStart)} looks like a 12-minute test. '
                'Check it ›',
                style: RunSoloType.body15.copyWith(color: t.inkPrimary),
              ),
            ),
          ),
        );
      },
    );
  }
}
