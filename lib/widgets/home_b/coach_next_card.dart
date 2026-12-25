import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../../app/format.dart';
import '../../state/coach_week.dart';
import '../../state/companion.dart';
import '../../theme/lanes.dart';
import '../../theme/theme.dart';
import '../section_card.dart';

/// The coach's next session and latest line, on Home under the plan card.
/// Fed by `GET /v1/me/next-session`; Home builds nothing when there is no
/// reply. When the coach moved the session it says so. The 4-week plan is not
/// changed by this card.
class CoachNextCard extends StatelessWidget {
  const CoachNextCard({
    super.key,
    required this.next,
    required this.now,
    this.changes = const [],
    this.onUndo,
  });

  final CoachNext next;
  final DateTime now;

  /// Runs the coach moved or eased for another sport, still to come.
  final List<CoachDay> changes;

  /// Puts one back on its own day (`quality` or `long`).
  final Future<CoachUndo> Function(CoachDay day, String type)? onUndo;

  /// The change behind the session shown, if any.
  CoachDay? _changeOf(CoachSession? s) {
    if (s == null) return null;
    for (final c in changes) {
      if (DateUtils.isSameDay(c.date, s.date)) return c;
    }
    return null;
  }

  /// A coach line older than this is not "latest" any more.
  static const Duration lineFresh = Duration(days: 7);

  static engine.IdentityLane laneOf(String type) => switch (type) {
    'long' => engine.IdentityLane.long,
    'quality' => engine.IdentityLane.speed,
    _ => engine.IdentityLane.aerobic,
  };

  /// "Today", "Tomorrow" or "Mon 19 Oct".
  static String dayWords(DateTime day, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final diff = DateTime(
      day.year,
      day.month,
      day.day,
    ).difference(today).inDays;
    return switch (diff) {
      0 => 'Today',
      1 => 'Tomorrow',
      _ => Fmt.dayDate(day),
    };
  }

  /// False when the session's day has already gone by.
  static bool upcoming(CoachSession s, DateTime now) =>
      upcomingDay(s.date, now);

  static bool upcomingDay(DateTime day, DateTime now) =>
      !day.isBefore(DateTime(now.year, now.month, now.day));

  /// The session to show: not one whose day has gone by.
  static CoachSession? sessionFor(CoachNext n, DateTime now) =>
      n.session != null && upcoming(n.session!, now) ? n.session : null;

  /// The line to show: not one older than [lineFresh].
  static CoachLine? lineFor(CoachNext n, DateTime now) =>
      n.line != null &&
          (n.line!.sentAt == null ||
              now.toUtc().difference(n.line!.sentAt!.toUtc()) < lineFresh)
      ? n.line
      : null;

  /// False when there is nothing worth a card.
  static bool visible(CoachNext n, DateTime now) =>
      sessionFor(n, now) != null || lineFor(n, now) != null;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final session = sessionFor(next, now);
    final line = lineFor(next, now);
    if (session == null && line == null) return const SizedBox.shrink();
    final mine = _changeOf(session);
    final others = [
      for (final c in changes)
        if (!identical(c, mine) && upcomingDay(c.date, now)) c,
    ];
    final moved = session != null && (session.moved || mine?.from != null);
    final was = session?.originalDate ?? mine?.from;
    final lane = session == null
        ? engine.IdentityLane.mid
        : laneOf(session.type);
    return SectionCard(
      key: const ValueKey('home-coach-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'YOUR COACH',
                  style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
                ),
              ),
              if (moved)
                // Ink plus an icon, not a colour: the lane colours already
                // mean something here.
                Container(
                  key: const ValueKey('home-coach-moved'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.x8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: t.inkPrimary,
                    borderRadius: BorderRadius.circular(Radii.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LaneIcon(LaneIcons.swap, size: 14, color: t.bgBase),
                      const SizedBox(width: 4),
                      Text(
                        'MOVED BY YOUR COACH',
                        style: RunSoloType.kicker.copyWith(
                          color: t.bgBase,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (session != null) ...[
            const SizedBox(height: Space.x8),
            Text(
              'NEXT SESSION',
              style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
            ),
            const SizedBox(height: Space.x4),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    key: const ValueKey('home-coach-lane'),
                    width: 5,
                    decoration: BoxDecoration(
                      color: t.laneFill(lane),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: Space.x8),
                  Expanded(
                    child: Text(
                      '${dayWords(session.date, now)}: ${session.title}',
                      key: const ValueKey('home-coach-session'),
                      style: RunSoloType.body17.copyWith(
                        color: t.inkPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (moved && was != null) ...[
              const SizedBox(height: Space.x4),
              Text(
                'Was ${Fmt.dayDate(was)}',
                key: const ValueKey('home-coach-was'),
                style: RunSoloType.label13.copyWith(color: t.inkSecondary),
              ),
            ],
            if (mine != null) CoachChange(day: mine, onUndo: onUndo),
          ],
          if (others.isNotEmpty) ...[
            const SizedBox(height: Space.x12),
            Text(
              'ALSO CHANGED',
              style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
            ),
            for (final c in others) ...[
              const SizedBox(height: Space.x8),
              Text(
                '${dayWords(c.date, now)}: ${c.title}'
                '${c.from == null ? '' : ', was ${Fmt.dayDate(c.from!)}'}',
                key: ValueKey('home-coach-also-${Fmt.dayDate(c.date)}'),
                style: RunSoloType.body15.copyWith(
                  color: t.inkPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              CoachChange(day: c, onUndo: onUndo),
            ],
          ],
          if (line != null) ...[
            if (session != null) const SizedBox(height: Space.x12),
            Text(
              line.headline,
              key: const ValueKey('home-coach-headline'),
              style: RunSoloType.body15.copyWith(
                color: t.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (line.body != null) ...[
              const SizedBox(height: Space.x4),
              Text(
                line.body!,
                key: const ValueKey('home-coach-body'),
                style: RunSoloType.body15.copyWith(color: t.inkSecondary),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Why a run changed, and the button that puts it back.
class CoachChange extends StatefulWidget {
  const CoachChange({super.key, required this.day, this.onUndo});
  final CoachDay day;
  final Future<CoachUndo> Function(CoachDay day, String type)? onUndo;

  static const List<String> _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  /// "Keep Thursday" for a run that moved; for one that was made easy, what
  /// comes back.
  static String label(CoachDay d, String type) {
    if (d.from != null && type == d.type) {
      return 'Keep ${_days[d.from!.weekday - 1]}';
    }
    return type == 'long' ? 'Keep the long run' : 'Keep the hard run';
  }

  @override
  State<CoachChange> createState() => _CoachChangeState();
}

class _CoachChangeState extends State<CoachChange> {
  bool _busy = false;
  String? _problem;

  Future<void> _undo(String type) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    var r = CoachUndo.failed;
    try {
      r = await widget.onUndo!(widget.day, type);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = switch (r) {
        CoachUndo.done => null,
        CoachUndo.over => 'That can no longer be put back.',
        CoachUndo.failed => 'Not changed. Try again when you are online.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final d = widget.day;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (d.why != null) ...[
          const SizedBox(height: Space.x4),
          Text(
            d.why!,
            key: const ValueKey('home-coach-why'),
            style: RunSoloType.body15.copyWith(color: t.inkSecondary),
          ),
        ],
        if (widget.onUndo != null)
          for (final type in d.undo) ...[
            const SizedBox(height: Space.x8),
            OutlinedButton(
              key: ValueKey('home-coach-undo-$type'),
              onPressed: _busy ? null : () => _undo(type),
              style: OutlinedButton.styleFrom(
                foregroundColor: t.inkPrimary,
                minimumSize: const Size.fromHeight(48),
                side: BorderSide(color: t.inkPrimary, width: 1.5),
                shape: const StadiumBorder(),
              ),
              child: Text(CoachChange.label(d, type)),
            ),
          ],
        if (_problem != null) ...[
          const SizedBox(height: Space.x4),
          Text(
            _problem!,
            key: const ValueKey('home-coach-undo-problem'),
            style: RunSoloType.label13.copyWith(color: t.semDanger),
          ),
        ],
      ],
    );
  }
}
