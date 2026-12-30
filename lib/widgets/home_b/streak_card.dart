import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../../state/progress_snapshot.dart';
import '../../theme/lanes.dart';
import '../../theme/theme.dart';
import '../section_card.dart';

/// The weekly streak with its freeze, on one line (title, freeze count,
/// eight week dots). The pause button shows only when it applies. One run in a
/// Monday-to-Sunday week keeps the streak alive; a freeze covers a missed
/// week. Eight dots: ran (filled), missed (hollow), frozen (ice), paused
/// (hollow with a pause bar). A paused week (ill or sore) neither counts nor
/// breaks; the runner can pause one herself or himself, no cap.
class StreakCard extends StatefulWidget {
  const StreakCard({
    super.key,
    required this.streak,
    required this.firstsDone,
    required this.firstsTotal,
    this.lane = engine.IdentityLane.aerobic,
    this.now,
    this.onPause,
    this.onUndoPause,
    this.undoable = const {},
    this.bare = false,
  });

  /// Inside another card (Home's week card): no card of its own.
  final bool bare;

  final WeeklyStreak streak;

  /// Firsts progress; no longer drawn on the one-line card (kept so
  /// callers need no change).
  final int firstsDone;
  final int firstsTotal;

  /// The lane of the weeks run (the dots); aerobic (green) on Home.
  final engine.IdentityLane lane;

  /// Today, to know when "Pause this week" may show (Thursday on).
  final DateTime? now;

  /// Pauses the week [weeksBack] weeks ago (0 = this week). Null hides the
  /// button.
  final ValueChanged<int>? onPause;

  /// Lifts a pause the runner made.
  final ValueChanged<int>? onUndoPause;

  /// Which of [weeksBack] 0 and 1 are the runner's own pauses (the coach's
  /// care weeks cannot be undone here).
  final Set<int> undoable;

  @override
  State<StreakCard> createState() => _StreakCardState();
}

class _StreakCardState extends State<StreakCard>
    with SingleTickerProviderStateMixin {
  /// This week's dot stamps down when the week's first run arrives.
  late final AnimationController _stamp = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  /// Waiting for the card to be seen: its tab and route on top and settled,
  /// and the card scrolled into view.
  bool _pending = false;
  bool _tickers = true;
  bool _still = false;
  double _screenHeight = 0;
  ModalRoute<Object?>? _route;
  Animation<double>? _covering;
  ScrollPosition? _scroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickers = TickerMode.valuesOf(context).enabled;
    _still = MediaQuery.disableAnimationsOf(context);
    _screenHeight = MediaQuery.sizeOf(context).height;
    _route = ModalRoute.of(context);
    final covering = _route?.secondaryAnimation;
    if (covering != _covering) {
      _covering?.removeStatusListener(_onCovering);
      _covering = covering?..addStatusListener(_onCovering);
    }
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_onScroll);
      _scroll = scroll?..addListener(_onScroll);
    }
  }

  void _onCovering(AnimationStatus status) => _onScroll();

  void _onScroll() {
    if (_pending && mounted) _stampWhenSeen();
  }

  void _stampWhenSeen() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !_pending || !_tickers) return;
        final route = _route;
        if (route != null &&
            (!route.isCurrent ||
                _covering?.status != AnimationStatus.dismissed)) {
          return;
        }
        final box = context.findRenderObject()! as RenderBox;
        final top = box.localToGlobal(Offset.zero).dy;
        if (top < 0 || top + box.size.height > _screenHeight) return;
        _pending = false;
        if (!_still) _stamp.forward(from: 0);
      })
      ..ensureVisualUpdate();
  }

  @override
  void didUpdateWidget(StreakCard old) {
    super.didUpdateWidget(old);
    // Only a real change between two loaded weeks: Home shows the empty
    // snapshot while it loads, and that is not a run.
    if (!identical(old.streak, ProgressSnapshot.empty.streak) &&
        !old.streak.thisWeekDone &&
        widget.streak.thisWeekDone) {
      _pending = true;
    }
  }

  @override
  void dispose() {
    _covering?.removeStatusListener(_onCovering);
    _scroll?.removeListener(_onScroll);
    _stamp.dispose();
    super.dispose();
  }

  /// The week the pause button would pause, or null. This week once it is
  /// Thursday with no run yet; else last week if it was missed (and no freeze
  /// covered it). Never for a runner with no streak history.
  int? get _pausable {
    final n = widget.now;
    if (widget.onPause == null || n == null) return null;
    if (widget.streak.recent.length < 2) return null;
    if (!widget.streak.recent.contains(engine.StreakWeek.ran)) return null;
    if (!widget.streak.thisWeekDone &&
        widget.streak.recent.last == engine.StreakWeek.missed &&
        n.weekday >= DateTime.thursday) {
      return 0;
    }
    if (widget.streak.recent[widget.streak.recent.length - 2] ==
        engine.StreakWeek.missed) {
      return 1;
    }
    return null;
  }

  /// A paused week of the runner's own that Undo can lift, this week first.
  int? get _undoable {
    if (widget.onUndoPause == null) return null;
    if (widget.streak.recent.length < 2) return null;
    if (widget.streak.recent.last == engine.StreakWeek.paused &&
        widget.undoable.contains(0)) {
      return 0;
    }
    if (widget.streak.recent[widget.streak.recent.length - 2] ==
            engine.StreakWeek.paused &&
        widget.undoable.contains(1)) {
      return 1;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    if (_pending) _stampWhenSeen();
    final weeks = widget.streak.weeks;
    final title = weeks == 0
        ? 'START A STREAK'
        : weeks == 1
        ? '1 WEEK STREAK'
        : '$weeks WEEK STREAK';
    final pausedNow =
        widget.streak.recent.isNotEmpty &&
        widget.streak.recent.last == engine.StreakWeek.paused &&
        !widget.streak.thisWeekDone;
    final pause = _pausable;
    final undo = pause == null ? _undoable : null;
    final freeze = widget.streak.freezesReady == 0
        ? 'No freeze ready'
        : widget.streak.freezesReady == 1
        ? '1 freeze ready'
        : '${widget.streak.freezesReady} freezes ready';
    // A plain card (Ledger): the lane colour is only on the weeks run.
    final body = Column(
      key: widget.bare ? const ValueKey('home-streak') : null,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          label: pausedNow ? '$title, paused, $freeze' : '$title, $freeze',
          child: ExcludeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RunSoloType.body15.copyWith(
                            color: t.inkPrimary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (widget.streak.freezesReady > 0 && weeks > 0) ...[
                        const SizedBox(width: Space.x4),
                        LaneIcon(
                          LaneIcons.cold,
                          size: 14,
                          color: t.laneFill(engine.IdentityLane.long),
                        ),
                        const SizedBox(width: 2),
                        Text(
                          '${widget.streak.freezesReady}',
                          style: RunSoloType.label13.copyWith(
                            color: t.inkSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: Space.x8),
                for (var i = 0; i < widget.streak.recent.length; i++) ...[
                  if (i > 0) const SizedBox(width: 3),
                  if (i == widget.streak.recent.length - 1)
                    AnimatedBuilder(
                      animation: _stamp,
                      builder: (context, child) => Transform.scale(
                        key: const ValueKey('streak-stamp'),
                        scale: 1 + 0.7 * math.sin(math.pi * _stamp.value),
                        child: child,
                      ),
                      child: _WeekDot(
                        state: widget.streak.recent[i],
                        lane: widget.lane,
                      ),
                    )
                  else
                    _WeekDot(state: widget.streak.recent[i], lane: widget.lane),
                ],
              ],
            ),
          ),
        ),
        if (pause != null || undo != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: ValueKey(pause != null ? 'streak-pause' : 'streak-undo'),
              style: TextButton.styleFrom(
                foregroundColor: t.inkSecondary,
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 48),
                alignment: Alignment.centerLeft,
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: () => pause != null
                  ? widget.onPause!(pause)
                  : widget.onUndoPause!(undo!),
              child: Text(
                pause == null
                    ? 'Undo pause'
                    : pause == 0
                    ? 'Sore or ill? Pause this week'
                    : 'Sore or ill last week? Pause it',
                style: RunSoloType.label13.copyWith(
                  color: t.inkSecondary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
      ],
    );
    if (widget.bare) return body;
    return SectionCard(key: const ValueKey('home-streak'), child: body);
  }
}

class _WeekDot extends StatelessWidget {
  const _WeekDot({required this.state, required this.lane});

  final engine.StreakWeek state;
  final engine.IdentityLane lane;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final ran = state == engine.StreakWeek.ran;
    final frozen = state == engine.StreakWeek.frozen;
    final paused = state == engine.StreakWeek.paused;
    final colour = frozen
        ? t.laneFill(engine.IdentityLane.long)
        : ran
        ? t.laneFill(lane)
        : t.inkPrimary;
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: ran || frozen ? colour : Colors.transparent,
        border: Border.all(
          color: ran || frozen
              ? colour
              : paused
              ? t.inkSecondary
              : t.inkMuted,
          width: 2,
        ),
      ),
      child: frozen
          ? Icon(Icons.ac_unit, size: 7, color: readableOn(colour))
          : paused
          ? Icon(Icons.pause, size: 7, color: t.inkSecondary)
          : null,
    );
  }
}
