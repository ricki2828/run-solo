import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;
import 'package:supreme_overlay/supreme_overlay.dart';

import '../../platform/deep_links.dart';
import '../../platform/health_app.dart';
import '../../platform/hs_brief.dart';
import '../../state/overlay_host.dart';
import '../../theme/theme.dart';
import '../section_card.dart';

/// Health Supreme's score on Home: today's number (by the phone's local date)
/// or a dash, never an older one. Read from Health Supreme on this phone; its
/// copy on the runner's server ([host], when linked) stands in when the phone's
/// is missing or from an earlier day. "No score yet" from the phone is today's
/// answer, so it is a dash whatever the server has. Nothing at all without Health Supreme, or when neither
/// has the field. A tap opens Health.
class HealthScoreChip extends StatefulWidget {
  const HealthScoreChip({
    super.key,
    required this.host,
    required this.now,
    this.brief,
  });

  final OverlayHost? host;

  /// Health Supreme's fresh brief, null when there is none.
  final HsBrief? brief;
  final DateTime Function() now;

  /// "+12 vs last week", with a real minus sign.
  static String deltaText(int d) => d == 0
      ? 'Same as last week'
      : '${d > 0 ? '+' : '−'}${d.abs()} vs last week';

  @override
  State<HealthScoreChip> createState() => _HealthScoreChipState();
}

class _HealthScoreChipState extends State<HealthScoreChip>
    with WidgetsBindingObserver {
  bool _installed = false;
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
    _atMidnight();
  }

  /// Back in the app: Health may have come or gone, and the day may have
  /// turned with no new reply to redraw on.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _check();
    _atMidnight();
    if (mounted) setState(() {});
  }

  /// Left open over midnight, yesterday's number turns into a dash.
  void _atMidnight() {
    _midnight?.cancel();
    final n = widget.now().toLocal();
    final next = DateTime(n.year, n.month, n.day + 1);
    _midnight = Timer(next.difference(n), () {
      if (!mounted) return;
      setState(() {});
      _atMidnight();
    });
  }

  Future<void> _check() async {
    final v = await HealthApp.installed();
    if (mounted && v != _installed) setState(() => _installed = v);
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final c = host?.overlay;
    return ListenableBuilder(
      listenable: Listenable.merge([host, c]),
      builder: (context, _) {
        if (!_installed) return const SizedBox.shrink();
        // The phone's date decides, never a reply's own "today". Staleness is
        // judged when shown too, matching ReadinessLine and Gym's HealthBrief.
        final now = widget.now().toLocal();
        final raw = widget.brief;
        final b = raw != null && !hsBriefStale(raw, now) ? raw : null;
        if (b?.scoreDay != null && b!.scoreDay == dayKey(now)) {
          return _chip(context, score: b.score, delta: b.scoreDelta);
        }
        final snap = host != null && host.on && c!.visible ? c.snapshot : null;
        final linked = snap != null && snap.hasProgress;
        if (!linked && b?.scoreDay == null) return const SizedBox.shrink();
        final p = linked ? snap.progress : null;
        final today = p != null && dayKey(p.day) == dayKey(c!.today);
        return _chip(
          context,
          score: today ? p.score : null,
          delta: today && p.score != null ? p.delta : null,
        );
      },
    );
  }

  /// The typed Today link; the plain launcher when Health cannot take it.
  static void _open() => unawaited(HealthApp.openLink(healthTodayLink()));

  Widget _chip(BuildContext context, {int? score, int? delta}) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final muted = RunSoloType.label13.copyWith(color: t.inkSecondary);
    return Padding(
      padding: const EdgeInsets.only(top: Space.x16),
      child: Semantics(
        button: true,
        container: true,
        excludeSemantics: true,
        onTap: _open,
        label: [
          score == null ? 'No health score today' : 'Health score $score',
          if (delta != null) HealthScoreChip.deltaText(delta),
          'Opens Health Supreme',
        ].join('. '),
        child: SectionCard(
          key: const ValueKey('health-score-chip'),
          padding: EdgeInsets.zero,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: _open,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.x16,
                    vertical: Space.x8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: Space.x8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'HEALTH SCORE',
                              style: RunSoloType.kicker.copyWith(
                                color: t.inkSecondary,
                              ),
                            ),
                            if (delta != null)
                              Text(
                                HealthScoreChip.deltaText(delta),
                                key: const ValueKey('health-score-delta'),
                                style: muted,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Space.x8),
                      if (score == null)
                        Text(
                          '–',
                          key: const ValueKey('health-score-dash'),
                          style: RunSoloType.body17.copyWith(
                            color: t.inkSecondary,
                          ),
                        )
                      else
                        Text(
                          '$score',
                          style: RunSoloType.title28.copyWith(
                            color: t.inkPrimary,
                          ),
                        ),
                      const SizedBox(width: Space.x4),
                      LaneIcon(LaneIcons.chevronRight, color: t.inkSecondary),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
