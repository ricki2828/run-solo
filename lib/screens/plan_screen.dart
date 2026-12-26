import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../app/format.dart';
import '../app/services.dart';
import '../platform/gateway.dart';
import '../state/block_plan.dart';
import '../state/coach_week.dart';
import '../state/load_guard.dart';
import '../state/home_progress.dart';
import '../theme/supreme.dart';
import '../theme/lanes.dart';
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';
import '../widgets/section_card.dart';

/// The 4-week block: build one, see every session with its reason, swap a
/// session or end the plan. Never blocks a run; Home's Start is what runs it.
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, this.now, this.coachChanges});
  final DateTime Function()? now;

  /// Tests; the app's own come from the overlay.
  @visibleForTesting
  final List<CoachDay>? coachChanges;

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  Future<PlanContext>? _ctx;
  bool _building = false;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ctx ??= _load();
  }

  Future<PlanContext> _load() async {
    final services = AppServices.of(context);
    final runs = await services.history.list();
    final live = services.live;
    var scores = const <engine.IdentityLane, engine.IdentityScore>{};
    if (live != null) {
      try {
        await live.prepare();
        scores = live.identityScores();
      } catch (_) {}
    }
    return PlanContext(
      runs: runs,
      scores: scores,
      now: _now,
      maxHr: services.maxHr.maxHr,
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ledgerTheme(Theme.of(context)),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final services = AppServices.of(context);
    return Scaffold(
      appBar: const RunAppBar(title: 'PLAN'),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            services.plans,
            services.settings,
            services.overlay,
          ]),
          builder: (context, _) => FutureBuilder<PlanContext>(
            future: _ctx,
            builder: (context, snap) {
              final ctx = snap.data;
              if (ctx == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final plan = services.plans.plan;
              final view = ctx.view(
                plan,
                loadDismissed: LoadDismissal.dismissed(
                  services.settings.settings,
                  ctx.now,
                ),
              );
              if (plan == null || view == null || _building) {
                return _CreateForm(
                  ctx: ctx,
                  onBuilt: () => setState(() => _building = false),
                );
              }
              return _PlanBody(
                view: view,
                ctx: ctx,
                changes:
                    widget.coachChanges ??
                    services.overlay?.coachChanges ??
                    const [],
                onBuildNext: () => setState(() => _building = true),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CreateForm extends StatefulWidget {
  const _CreateForm({required this.ctx, required this.onBuilt});
  final PlanContext ctx;
  final VoidCallback onBuilt;

  @override
  State<_CreateForm> createState() => _CreateFormState();
}

class _CreateFormState extends State<_CreateForm> {
  engine.IdentityLane? _lane;
  int _perWeek = 3;

  static const _blurb = {
    engine.IdentityLane.aerobic: 'Your engine. Built on Norwegian 4x4s.',
    engine.IdentityLane.speed: 'Short, fast reps.',
    engine.IdentityLane.mid: 'Strength at 5K to 10K pace.',
    engine.IdentityLane.long: 'Long runs, building to 15K+.',
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final settings = services.settings.settings;
    final age = settings.birthYear == null
        ? null
        : widget.ctx.now.year - settings.birthYear!;
    final lane =
        _lane ??
        Recommendation.of(
          widget.ctx.scores,
          widget.ctx.runs,
          now: widget.ctx.now,
          sex: settings.profileSex,
          age: age,
          presetEdits: settings.allPresetEdits,
        ).lane;
    final name = lane.name.toUpperCase();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.screenGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'BUILD YOUR 4 WEEKS',
            style: RunSoloType.display44.copyWith(color: t.inkPrimary),
          ),
          Text(
            'A plan around your scores. It follows what you actually run, and '
            'a missed session is skipped, never piled on.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x24),
          Text(
            'WHAT TO IMPROVE',
            style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x8),
          Row(
            children: [
              for (final l in engine.IdentityLane.values) ...[
                if (l != engine.IdentityLane.values.first)
                  const SizedBox(width: Space.x8),
                Expanded(
                  child: _LaneChip(
                    key: ValueKey('plan-lane-${l.name}'),
                    lane: l,
                    selected: l == lane,
                    onSelected: () => setState(() => _lane = l),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: Space.x8),
          Text(
            _blurb[lane]!,
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x24),
          Text(
            'RUNS A WEEK',
            style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
          ),
          Row(
            children: [
              IconButton(
                key: const ValueKey('plan-fewer'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Fewer runs',
                onPressed: _perWeek > engine.BlockPlanner.minPerWeek
                    ? () => setState(() => _perWeek--)
                    : null,
                icon: const LaneIcon(LaneIcons.minus, stroke: LaneIcon.bold),
              ),
              Text(
                '$_perWeek',
                key: const ValueKey('plan-per-week'),
                style: RunSoloType.display44.copyWith(color: t.inkPrimary),
              ),
              IconButton(
                key: const ValueKey('plan-more'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'More runs',
                onPressed: _perWeek < engine.BlockPlanner.maxPerWeek
                    ? () => setState(() => _perWeek++)
                    : null,
                icon: const LaneIcon(LaneIcons.plus, stroke: LaneIcon.bold),
              ),
            ],
          ),
          Text(
            'Weeks run Monday to Sunday, so your first week may be short. Week 3 '
            'or 4 is lighter. Week 4 ends with a test that re-measures $name.',
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x24),
          RunButton(
            key: const ValueKey('plan-build'),
            label: 'Build my 4 weeks',
            onPressed: () async {
              await services.plans.create(
                engine.BlockPlanner.build(
                  lane: lane,
                  perWeek: _perWeek,
                  start: widget.ctx.now,
                  baseline: widget.ctx.baseline,
                ),
              );
              widget.onBuilt();
            },
          ),
        ],
      ),
    );
  }
}

/// A lane chip: selected = filled in the lane's own colour (each score keeps
/// its colour, ui review 24-Oct #21), unselected = hairline outline.
class _LaneChip extends StatelessWidget {
  const _LaneChip({
    super.key,
    required this.lane,
    required this.selected,
    required this.onSelected,
  });
  final engine.IdentityLane lane;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final fill = t.laneFill(lane);
    return Semantics(
      button: true,
      selected: selected,
      label: lane.name,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSelected,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          decoration: BoxDecoration(
            color: selected ? fill : t.bgRaised,
            borderRadius: SupremeTheme.pill(context, Radii.button),
            border: Border.all(
              color: selected
                  ? fill
                  : onLedger(t)
                  ? Colors.transparent
                  : t.lineHair,
              width: 2,
            ),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              lane.name.toUpperCase(),
              style: RunSoloType.body15.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? readableOn(fill) : t.laneText(lane),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The plan as it stands: the count, three weeks at once with one of them
/// open, and the week left over as a line.
class _PlanBody extends StatefulWidget {
  const _PlanBody({
    required this.view,
    required this.ctx,
    required this.changes,
    required this.onBuildNext,
  });
  final engine.BlockView view;
  final PlanContext ctx;

  /// What the coach moved or eased, still to come.
  final List<CoachDay> changes;
  final VoidCallback onBuildNext;

  @override
  State<_PlanBody> createState() => _PlanBodyState();
}

class _PlanBodyState extends State<_PlanBody> {
  /// The week picked by hand; null follows the current one.
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final services = AppServices.of(context);
    final view = widget.view;
    final now = view.currentWeek ?? engine.BlockPlanner.weeks;
    final open = _picked ?? now;
    final weeks = PlanText.threeWeeks(now, open);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.screenGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PlanHero(view: view, ctx: widget.ctx),
          if (view.finished) ...[
            const SizedBox(height: Space.x12),
            RunButton(
              key: const ValueKey('plan-build-next'),
              label: 'Build the next 4 weeks',
              onPressed: widget.onBuildNext,
            ),
          ],
          const SizedBox(height: Space.x12),
          Row(
            children: [
              for (final w in weeks) ...[
                if (w != weeks.first) const SizedBox(width: Space.x8),
                Expanded(
                  child: _WeekTab(
                    key: ValueKey('plan-tab-$w'),
                    label: [
                      'Week $w',
                      if (w == view.currentWeek)
                        'now'
                      else if (view.weeks[w - 1].any((s) => s.session.isTest))
                        'test',
                    ],
                    selected: w == open,
                    onTap: () => setState(() => _picked = w),
                  ),
                ),
              ],
            ],
          ),
          for (final w in weeks) ...[
            const SizedBox(height: Space.x12),
            _WeekCard(
              view: view,
              week: w,
              open: w == open,
              ctx: widget.ctx,
              changes: widget.changes,
              onOpen: () => setState(() => _picked = w),
            ),
          ],
          for (var w = 1; w <= engine.BlockPlanner.weeks; w++)
            if (!weeks.contains(w))
              InkWell(
                key: ValueKey('plan-other-week-$w'),
                onTap: () => setState(() => _picked = w),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(vertical: Space.x12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            'Week $w',
                            PlanText.weekRange(view, w),
                            PlanText.weekCount(view, w),
                          ].join(' · '),
                          style: RunSoloType.label13.copyWith(
                            color: t.inkSecondary,
                          ),
                        ),
                      ),
                      LaneIcon(
                        LaneIcons.chevronRight,
                        size: 20,
                        color: t.inkSecondary,
                      ),
                    ],
                  ),
                ),
              ),
          const SizedBox(height: Space.x12),
          Text(
            'Paces are True Pace estimates from your recent runs: flat ground, '
            'cool day.',
            style: RunSoloType.label13.copyWith(color: t.inkMuted),
          ),
          const SizedBox(height: Space.x12),
          RunButton.tertiary(
            key: const ValueKey('plan-end'),
            label: 'End plan',
            onPressed: () => _confirmEnd(context, services),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmEnd(BuildContext context, AppServices services) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('End this plan?'),
        content: const Text('Your runs stay. Only the plan goes.'),
        actions: [
          TextButton(
            style: dialogButton(),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep plan'),
          ),
          TextButton(
            style: dialogButton(DialogAction.destructive),
            key: const ValueKey('plan-end-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('End plan'),
          ),
        ],
      ),
    );
    if (ok == true) await services.plans.end();
  }
}

/// The block's name, how many sessions counted, a mark for each, and the pace
/// its main session aims at.
class _PlanHero extends StatelessWidget {
  const _PlanHero({required this.view, required this.ctx});
  final engine.BlockView view;
  final PlanContext ctx;

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final plan = view.plan;
    final muted = RunSoloType.body15.copyWith(color: Ledger.heroInkMuted);
    final counts = PlanText.countLine(view);
    final tests = view.all
        .where(
          (s) =>
              s.session.isTest &&
              (s.status == engine.BlockStatus.next ||
                  s.status == engine.BlockStatus.planned),
        )
        .length;
    final left = view.all
        .where(
          (s) =>
              s.status == engine.BlockStatus.next ||
              s.status == engine.BlockStatus.planned,
        )
        .length;
    final target = PlanText.blockTarget(
      plan,
      ctx.vdot,
      services.settings.settings.units,
      paces: services.currentTargetPaces(),
    );
    return Container(
      key: const ValueKey('plan-hero'),
      padding: const EdgeInsets.all(Ledger.cardPad),
      decoration: BoxDecoration(
        color: Ledger.hero,
        borderRadius: BorderRadius.circular(Ledger.radiusHero),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${plan.lane.name.toUpperCase()} BLOCK',
                    style: RunSoloType.display44.copyWith(
                      fontSize: 36,
                      color: Ledger.heroInk,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Space.x16),
              Text(
                '${view.doneCount}/${view.totalCount}',
                key: const ValueKey('plan-count'),
                semanticsLabel:
                    '${view.doneCount} of ${view.totalCount} counted',
                style: RunSoloType.display44.copyWith(
                  fontSize: 36,
                  color: Ledger.heroInk,
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  view.finished
                      ? 'Done: ${view.doneCount} of ${view.totalCount} '
                            'sessions.'
                      : 'Week ${view.currentWeek} of 4 · ${plan.perWeek} runs '
                            'a week',
                  key: const ValueKey('plan-summary'),
                  style: muted,
                ),
              ),
              const SizedBox(width: Space.x8),
              ExcludeSemantics(child: Text('counted', style: muted)),
            ],
          ),
          const SizedBox(height: Space.x12),
          ExcludeSemantics(child: _Marks(view: view)),
          const SizedBox(height: Space.x8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: Space.x12,
            children: [
              Text(
                counts.isEmpty ? 'Nothing done yet' : counts,
                key: const ValueKey('plan-counts'),
                style: muted,
              ),
              if (left > 0)
                Text(
                  '$left left${tests > 0 ? ', $tests test' : ''}',
                  style: muted,
                ),
            ],
          ),
          if (view.shifts > 0) ...[
            const SizedBox(height: Space.x8),
            Text(
              PlanText.shiftLine(view.shifts),
              style: RunSoloType.body15.copyWith(color: Ledger.heroInk),
            ),
          ],
          if (target != null && !view.finished) ...[
            const SizedBox(height: Space.x12),
            const Divider(height: 1, color: Ledger.heroInkMuted),
            const SizedBox(height: Space.x12),
            Row(
              children: [
                const LaneIcon(
                  LaneIcons.timer,
                  size: 20,
                  color: Ledger.heroInk,
                ),
                const SizedBox(width: Space.x8),
                Expanded(
                  child: Text(
                    target,
                    key: const ValueKey('plan-target'),
                    style: RunSoloType.body15.copyWith(
                      color: Ledger.heroInk,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One mark a session, week by week: filled is done, an outline in the same
/// green is eased, a thin outline is skipped, ink outline is the test.
class _Marks extends StatelessWidget {
  const _Marks({required this.view});
  final engine.BlockView view;

  @override
  Widget build(BuildContext context) {
    BoxDecoration mark(engine.BlockSessionState s) {
      final (Color? fill, Color? line) = switch (s.status) {
        engine.BlockStatus.done when s.eased => (null, Ledger.success),
        engine.BlockStatus.done => (Ledger.success, null),
        engine.BlockStatus.missed => (null, Ledger.heroInkMuted),
        _ when s.session.isTest => (null, Ledger.heroInk),
        _ => (Ledger.heroInkMuted.withValues(alpha: 0.55), null),
      };
      return BoxDecoration(
        color: fill,
        border: line == null
            ? null
            : Border.all(
                color: line,
                width: s.status == engine.BlockStatus.missed ? 1 : 2,
              ),
        borderRadius: BorderRadius.circular(4),
      );
    }

    return Row(
      children: [
        for (final (i, week) in view.weeks.indexed) ...[
          if (i > 0) const SizedBox(width: Space.x8),
          for (final (k, s) in week.indexed) ...[
            if (k > 0) const SizedBox(width: 3),
            Expanded(
              child: SizedBox(
                height: 8,
                child: DecoratedBox(decoration: mark(s)),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _WeekTab extends StatelessWidget {
  const _WeekTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final List<String> label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: SupremeTheme.pill(context, Radii.chip),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.x4,
            vertical: Space.x8,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? t.inkPrimary : t.bgSunken,
            borderRadius: SupremeTheme.pill(context, Radii.chip),
          ),
          child: Text(
            label.join(' · '),
            textAlign: TextAlign.center,
            style: RunSoloType.label13.copyWith(
              color: selected ? t.bgBase : t.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _WeekCard extends StatelessWidget {
  const _WeekCard({
    required this.view,
    required this.week,
    required this.open,
    required this.ctx,
    required this.changes,
    required this.onOpen,
  });
  final engine.BlockView view;
  final int week;
  final bool open;
  final PlanContext ctx;
  final List<CoachDay> changes;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final units = AppServices.of(context).settings.settings.units;
    final tag = PlanText.weekTag(view.plan, week);
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('plan-week-$week'),
            onTap: open ? null : onOpen,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      'WEEK $week',
                      // The block's lane colour, kept at full strength for
                      // 4.5:1.
                      style: RunSoloType.heading19.copyWith(
                        color: t.laneText(view.plan.lane),
                      ),
                    ),
                    if (tag != null) ...[
                      const SizedBox(width: Space.x8),
                      Expanded(
                        child: Text(
                          tag,
                          style: RunSoloType.micro11.copyWith(
                            color: t.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: Space.x12,
                  children: [
                    Text(
                      PlanText.weekRange(view, week),
                      key: ValueKey('plan-week-$week-range'),
                      style: small,
                    ),
                    Text(
                      PlanText.weekTotals(view, week, ctx.planRuns, units),
                      key: ValueKey('plan-week-$week-totals'),
                      style: small,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.x4),
          for (final s in view.weeks[week - 1])
            _SessionRow(
              state: s,
              ctx: ctx,
              units: units,
              open: open,
              change: coachChangeOf(s, changes),
            ),
        ],
      ),
    );
  }
}

/// One session: its day, what it is and where it stands. A tap opens the
/// rest: why it is there, the pace, what changed it, and the swap.
class _SessionRow extends StatelessWidget {
  const _SessionRow({
    required this.state,
    required this.ctx,
    required this.units,
    required this.open,
    this.change,
  });
  final engine.BlockSessionState state;
  final PlanContext ctx;
  final Units units;

  /// In the open week: also the pace, and the swap at hand.
  final bool open;
  final CoachDay? change;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final s = state.session;
    final st = state.status;
    final toDo =
        st == engine.BlockStatus.planned || st == engine.BlockStatus.next;
    final swaps = toDo && !s.isTest;
    final moved = change?.from != null;
    final (icon, tag, tagColor) = switch (st) {
      engine.BlockStatus.done => (
        LaneIcons.checkCircle,
        state.eased ? 'EASED' : 'DONE',
        t.semImproving,
      ),
      engine.BlockStatus.missed => (
        LaneIcons.ringDashed,
        'SKIPPED',
        t.inkSecondary,
      ),
      _ when s.isTest => (LaneIcons.target, 'TEST', t.inkPrimary),
      engine.BlockStatus.next => (LaneIcons.playRing, 'NEXT', t.inkPrimary),
      engine.BlockStatus.planned when moved => (
        LaneIcons.forward,
        'MOVED',
        t.inkSecondary,
      ),
      engine.BlockStatus.planned => (LaneIcons.ring, '', t.inkSecondary),
    };
    final second = PlanText.rowLine(
      state,
      ctx.planRuns,
      units,
      change: change,
      // A softened session says why instead.
      target: toDo && (open || s.isTest) && !state.softened
          ? PlanText.rowTarget(
              s,
              ctx.vdot,
              units,
              paces: AppServices.of(context).currentTargetPaces(),
            )
          : null,
    );
    final quiet = st == engine.BlockStatus.missed;
    final date = change?.date ?? state.date;
    // Its own Material, or the press highlight paints under the week card.
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey('plan-row-${s.id}'),
        onTap: () => _details(context),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: Space.x8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: LaneIcon(icon, size: 20, color: tagColor),
              ),
              const SizedBox(width: Space.x12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text:
                                '${engine.BlockResolver.dayName(date)} '
                                '${date.day}  ',
                            style: TextStyle(
                              fontWeight: quiet ? null : FontWeight.w700,
                            ),
                          ),
                          TextSpan(text: '${s.name} · ${s.size}'),
                        ],
                      ),
                      style: RunSoloType.body15.copyWith(
                        color: quiet ? t.inkSecondary : t.inkPrimary,
                      ),
                    ),
                    if (second != null)
                      Text(
                        second,
                        style: RunSoloType.label13.copyWith(
                          color: t.inkSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: Space.x8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (tag.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        tag,
                        style: RunSoloType.micro11.copyWith(color: tagColor),
                      ),
                    ),
                  if (open && swaps)
                    IconButton(
                      key: ValueKey('plan-swap-${s.id}'),
                      tooltip: 'Swap ${s.name}',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      padding: EdgeInsets.zero,
                      alignment: Alignment.centerRight,
                      onPressed: () => _swap(context),
                      icon: LaneIcon(
                        LaneIcons.swap,
                        size: 20,
                        color: t.inkSecondary,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _details(BuildContext context) async {
    final s = state.session;
    final toDo =
        state.status == engine.BlockStatus.planned ||
        state.status == engine.BlockStatus.next;
    final lines = [
      ?PlanText.rowLine(state, ctx.planRuns, units, change: change),
      if (state.eased) PlanText.easedRule,
      ?state.note,
      // A softened session's own reason says why; the row shows it already.
      if (!state.softened) s.reason,
      if (toDo)
        PlanText.targetLine(
          s,
          ctx.vdot,
          units,
          paces: AppServices.of(context).currentTargetPaces(),
        ),
    ];
    final swap = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) {
        final t = Theme.of(sheet).extension<RunSoloTokens>()!;
        return SafeArea(
          child: SingleChildScrollView(
            key: const ValueKey('plan-details'),
            padding: const EdgeInsets.fromLTRB(
              Space.screenGutter,
              Space.x16,
              Space.screenGutter,
              Space.x24,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                RunSheetHeader(title: s.name),
                Text(
                  '${Fmt.dayDate(change?.date ?? state.date)} · ${s.size}',
                  style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                ),
                for (final l in lines) ...[
                  const SizedBox(height: Space.x12),
                  Text(
                    l,
                    style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                  ),
                ],
                if (toDo && !s.isTest) ...[
                  const SizedBox(height: Space.x12),
                  RunButton.tertiary(
                    key: const ValueKey('plan-details-swap'),
                    label: 'Swap this session',
                    onPressed: () => Navigator.of(sheet).pop(true),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (swap == true && context.mounted) await _swap(context);
  }

  Future<void> _swap(BuildContext context) async {
    final services = AppServices.of(context);
    final alts = engine.BlockPlanner.alternatives(state.session);
    if (alts.isEmpty) return;
    final picked = await showModalBottomSheet<engine.BlockSession>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(Space.cardPadding),
              child: Text(
                'SWAP ${state.session.name.toUpperCase()}',
                style: RunSoloType.heading19,
              ),
            ),
            for (final a in alts)
              ListTile(
                key: ValueKey(
                  'plan-alt-${a.presetId ?? a.kind.name}-${a.minutes ?? a.reps}',
                ),
                title: Text('${a.name} · ${a.size}'),
                onTap: () => Navigator.of(ctx).pop(a),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await services.plans.swap(picked);
  }
}
