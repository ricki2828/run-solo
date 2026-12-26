import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIcons;

import '../../app/format.dart';
import '../../state/coach_week.dart';
import '../../state/companion.dart';
import '../../state/training_week.dart';
import '../../theme/theme.dart';
import '../section_card.dart';
import 'coach_next_card.dart';

/// The words and colours of one sport, the same in every part of the week.
abstract final class SportLook {
  static Color fill(RunSoloTokens t, String kind) => switch (kind) {
    'run' => t.typeGoal,
    'gym' => t.typeTrail,
    'hockey' => t.typeIntervals,
    _ => t.inkSecondary,
  };

  static String word(String kind) => switch (kind) {
    'run' => 'Run',
    'gym' => 'Gym',
    'other' => 'Other sport',
    _ => '${kind[0].toUpperCase()}${kind.substring(1).replaceAll('_', ' ')}',
  };

  /// "3.5": strain has one decimal everywhere.
  static String strain(double v) => v.toStringAsFixed(1);

  static String time(int minutes) => minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
}

/// Home's coach area as the week (design "Coach week B"): the seven days with
/// every sport in them, the chosen day, and each run the coach moved with its
/// way back. Home shows it only while the server sends the week; without it
/// the old cards stand there as before.
class CoachWeekBlock extends StatefulWidget {
  const CoachWeekBlock({
    super.key,
    required this.week,
    required this.now,
    required this.onDetails,
    this.next,
    this.changes = const [],
    this.onUndo,
    this.runTitle,
    this.ownPlan = false,
    this.canEdit,
    this.onEdit,
    this.ranHere,
    this.asOf,
  });

  final TrainingWeek week;
  final DateTime now;
  final CoachNext? next;
  final List<CoachDay> changes;
  final Future<CoachUndo> Function(CoachDay day, String type)? onUndo;

  /// What the runner's own plan calls the run of a day.
  final String? Function(DateTime day)? runTitle;

  /// The app has its own plan for this week: the coach's default week
  /// ([CoachSession.derived]) names none of its runs.
  final bool ownPlan;

  /// The daily check-in of a past day, while it can still be changed.
  final bool Function(DateTime day)? canEdit;
  final ValueChanged<DateTime>? onEdit;

  /// Is a run of that day on this phone? The week is the server's, and may not
  /// have it (yet).
  final bool Function(DateTime day)? ranHere;

  /// When the week was read, if a later read failed.
  final DateTime? asOf;

  final VoidCallback onDetails;

  @override
  State<CoachWeekBlock> createState() => _CoachWeekBlockState();
}

class _CoachWeekBlockState extends State<CoachWeekBlock> {
  /// Null: today, also after midnight.
  DateTime? _picked;

  DateTime get _today => engine.dateOnly(widget.now);

  DateTime get _day {
    final p = _picked;
    if (p == null || engine.addDays(p, 1 - p.weekday) != widget.week.monday) {
      return _today;
    }
    return p;
  }

  List<CoachDay> get _changes => [
    for (final c in widget.changes)
      if (CoachNextCard.upcomingDay(c.date, widget.now)) c,
  ];

  /// The coach's next run. Not when this week has no such run and the coach did
  /// not move it: the week follows the runner's own plan, so that is another
  /// plan's day.
  CoachSession? get _next {
    final n = widget.next;
    final s = n == null ? null : CoachNextCard.sessionFor(n, widget.now);
    if (s != null && s.derived && widget.ownPlan) return null;
    if (s == null || s.moved) return s;
    if (!s.date.isBefore(engine.addDays(widget.week.monday, 7))) return s;
    return widget.week.on(s.date).any((x) => x.kind == 'run') ? s : null;
  }

  CoachDay? _changeOn(DateTime day) =>
      _changes.where((c) => DateUtils.isSameDay(c.date, day)).firstOrNull;

  /// One name for one run: the session's own, else what the moved card calls
  /// it. The size stays with its number.
  String _nextTitle(CoachSession s) =>
      (s.name ?? _changeOn(s.date)?.title ?? s.title).replaceAll(
        ' km',
        '\u00a0km',
      );

  String _title(TrainingSession s) {
    if (s.kind != 'run' || s.done) return SportLook.word(s.kind);
    final next = _next;
    if (next != null && DateUtils.isSameDay(next.date, s.date)) {
      return _nextTitle(next);
    }
    if (_changeOn(s.date) case final c?) return c.title;
    return switch (s.type) {
      'easy' => 'Easy run',
      'long' => 'Long run',
      'quality' => 'Hard run',
      _ => widget.runTitle?.call(s.date) ?? 'Run',
    };
  }

  @override
  Widget build(BuildContext context) {
    final next = _next;
    final changes = _changes;
    // The coach moved the next run itself (after a check-in), not for a sport:
    // it has a day it came from, and no way back here.
    final moved =
        next != null &&
        next.moved &&
        !changes.any((c) => DateUtils.isSameDay(c.date, next.date));
    return Column(
      key: const ValueKey('coach-week'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WeekCard(
          week: widget.week,
          today: _today,
          asOf: widget.asOf,
          selected: _day,
          moves: [
            for (final c in changes)
              if (c.from != null) (from: c.from!, to: c.date),
            if (moved && next.originalDate != null)
              (from: next.originalDate!, to: next.date),
          ],
          onDay: (d) => setState(() => _picked = d),
          onDetails: widget.onDetails,
        ),
        const SizedBox(height: Space.x12),
        _DayCard(
          day: _day,
          today: _today,
          sessions: widget.week.on(_day),
          title: _title,
          ranHere: widget.ranHere?.call(_day) ?? false,
          next: next != null && next.date.isAfter(_today)
              ? '${CoachNextCard.dayWords(next.date, widget.now)}, '
                    '${_nextTitle(next)}'
              : null,
          onEdit: widget.onEdit != null && (widget.canEdit?.call(_day) ?? false)
              ? () => widget.onEdit!(_day)
              : null,
        ),
        for (final c in changes) ...[
          const SizedBox(height: Space.x12),
          _MoveCard(
            key: ValueKey('coach-week-move-${Fmt.dayDate(c.date)}'),
            title: c.title,
            date: c.date,
            from: c.from,
            now: widget.now,
            child: CoachChange(day: c, onUndo: widget.onUndo),
          ),
        ],
        if (moved) ...[
          const SizedBox(height: Space.x12),
          _MoveCard(
            key: const ValueKey('coach-week-move-next'),
            title: _nextTitle(next),
            date: next.date,
            from: next.originalDate,
            now: widget.now,
          ),
        ],
      ],
    );
  }
}

typedef _Move = ({DateTime from, DateTime to});

class _WeekCard extends StatelessWidget {
  const _WeekCard({
    required this.week,
    required this.today,
    required this.asOf,
    required this.selected,
    required this.moves,
    required this.onDay,
    required this.onDetails,
  });

  final TrainingWeek week;
  final DateTime today, selected;
  final DateTime? asOf;
  final List<_Move> moves;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onDetails;

  static const double barsHeight = 96;

  /// Room above the bars for the moved arrow.
  static const double arrowRoom = 30;

  static String usualLine(TrainingWeek w) {
    final u = w.usual;
    if (u != null) {
      return '${(w.doneStrain / u * 100).round()}% of your usual week, '
          '${SportLook.strain(u)}';
    }
    return 'Your usual week shows after ${w.usualNeeds} full weeks. '
        '${w.usualWeeks} so far.';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final days = [for (var i = 0; i < 7; i++) engine.addDays(week.monday, i)];
    double total(DateTime d) =>
        week.on(d).fold(0.0, (a, s) => a + (s.strain ?? 0));
    final top = days.map(total).fold(0.0, math.max);
    // Only a move inside this week can be drawn; the others have their card.
    int at(DateTime d) => days.indexWhere((x) => DateUtils.isSameDay(x, d));
    final inWeek = [
      for (final m in moves)
        if (at(m.from) >= 0 && at(m.to) >= 0) (from: at(m.from), to: at(m.to)),
    ];
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final doneSports = [
      for (final s in week.split)
        if (s.done > 0) s,
    ]..sort((a, b) => b.done.compareTo(a.done));
    // No empty room: for the arrow only with a move, for bars only with one.
    final arrow = inWeek.isEmpty ? 0.0 : arrowRoom;
    final bars = week.sessions.isEmpty ? 0.0 : barsHeight;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'YOUR WEEK, EVERY SPORT',
            style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
          ),
          const SizedBox(height: Space.x4),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: Space.x12,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    SportLook.strain(week.doneStrain),
                    key: const ValueKey('coach-week-done'),
                    style: RunSoloType.display44.copyWith(color: t.inkPrimary),
                  ),
                  const SizedBox(width: Space.x4),
                  Text(
                    week.anyEstimated ? 'strain, estimated' : 'strain',
                    style: small,
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x4),
                child: Text(
                  [
                    '${week.doneCount} done',
                    if (week.plannedCount > 0) '${week.plannedCount} planned',
                    if (week.doneMinutes > 0) SportLook.time(week.doneMinutes),
                  ].join(' · '),
                  key: const ValueKey('coach-week-count'),
                  style: small.copyWith(color: t.inkPrimary),
                ),
              ),
            ],
          ),
          Text(
            usualLine(week),
            key: const ValueKey('coach-week-usual'),
            style: small,
          ),
          if (asOf case final at?)
            Text(
              'As of ${DateUtils.isSameDay(at, today) ? '' : '${Fmt.dayDate(at)}, '}'
              '${Fmt.hhmm(at)}',
              key: const ValueKey('coach-week-as-of'),
              style: small,
            ),
          if (week.plannedCount > 0)
            Text('Solid is done, striped is planned.', style: small),
          const SizedBox(height: Space.x12),
          Stack(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, d) in days.indexed)
                    Expanded(
                      child: _DayColumn(
                        day: d,
                        sessions: week.on(d),
                        total: total(d),
                        top: top,
                        above: arrow,
                        room: bars,
                        today: d == today,
                        past: d.isBefore(today),
                        selected: d == selected,
                        ghost: inWeek
                            .where((m) => m.from == i)
                            .map((m) => total(days[m.to]))
                            .firstOrNull,
                        onTap: () => onDay(d),
                      ),
                    ),
                ],
              ),
              if (inWeek.isNotEmpty)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: arrow,
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('coach-week-arrow'),
                      painter: _MovePainter(inWeek, t.semWarn),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.x8),
          Divider(height: 1, color: t.lineHair),
          InkWell(
            key: const ValueKey('coach-week-details'),
            onTap: onDetails,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.x8),
                      child: Wrap(
                        spacing: Space.x12,
                        runSpacing: Space.x4,
                        children: [
                          for (final s in doneSports)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SportDot(kind: s.kind),
                                const SizedBox(width: 6),
                                Text(
                                  '${SportLook.word(s.kind)} '
                                  '${SportLook.strain(s.done)}',
                                  style: small.copyWith(color: t.inkPrimary),
                                ),
                              ],
                            ),
                          if (doneSports.isEmpty)
                            Text('Nothing done yet this week', style: small),
                        ],
                      ),
                    ),
                  ),
                  Text(
                    'Details',
                    style: RunSoloType.body15.copyWith(
                      color: t.inkPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  LaneIcon(
                    LaneIcons.chevronRight,
                    size: 18,
                    color: t.inkPrimary,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SportDot extends StatelessWidget {
  const SportDot({super.key, required this.kind});
  final String kind;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: SportLook.fill(
        Theme.of(context).extension<RunSoloTokens>()!,
        kind,
      ),
      shape: BoxShape.circle,
    ),
  );
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.day,
    required this.sessions,
    required this.total,
    required this.top,
    required this.above,
    required this.room,
    required this.today,
    required this.past,
    required this.selected,
    required this.ghost,
    required this.onTap,
  });

  final DateTime day;
  final List<TrainingSession> sessions;
  final double total, top;

  /// Room for the arrow over the bars, and for the bars.
  final double above, room;
  final bool today, past, selected;

  /// The strain of the run that left this day; null when none did.
  final double? ghost;
  final VoidCallback onTap;

  static const List<String> _names = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  /// A session nobody knows the strain of: a low open bar, no figure.
  static const double _stub = 16;

  double _height(double v) =>
      top <= 0 ? _stub : math.max(6, v / top * _WeekCard.barsHeight);

  /// The bars of the day from the top down; together never over the room there
  /// is, also with a session of unknown strain on the heaviest day.
  List<double> get _heights {
    final h = [
      for (final s in sessions) s.strain == null ? _stub : _height(s.strain!),
    ];
    final sum = h.fold(0.0, (a, b) => a + b);
    final room = _WeekCard.barsHeight - sessions.length;
    return sum <= room ? h : [for (final x in h) x * room / sum];
  }

  String get _says {
    final what = [
      for (final s in sessions)
        '${SportLook.word(s.kind)} ${s.done ? 'done' : 'planned'}, '
            '${s.strain == null ? 'strain not known' : '${SportLook.strain(s.strain!)} strain'}',
      if (ghost != null) 'a run moved away from here',
      if (sessions.isEmpty && ghost == null)
        past ? 'nothing recorded' : 'no run planned',
    ];
    return '${Fmt.dayDate(day)}${today ? ', today' : ''}: ${what.join('; ')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final done = sessions.isNotEmpty && sessions.every((s) => s.done);
    final kinds = {for (final s in sessions) s.kind};
    final gone = ghost;
    return Semantics(
      button: true,
      selected: selected,
      label: _says,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('coach-week-day-${day.weekday}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.chip),
        child: Column(
          children: [
            SizedBox(height: above),
            SizedBox(
              height: room == 0 ? 0 : 22,
              child: total > 0
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        SportLook.strain(total),
                        style: RunSoloType.heading19.copyWith(
                          color: t.inkPrimary,
                        ),
                      ),
                    )
                  : null,
            ),
            SizedBox(
              height: room,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: sessions.isEmpty && gone != null
                      ? _GhostBar(
                          height: math.max(34, _height(gone)),
                          ink: t.inkSecondary,
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (i, s) in sessions.indexed)
                              Container(
                                width: double.infinity,
                                height: _heights[i],
                                margin: const EdgeInsets.only(top: 1),
                                child: CustomPaint(
                                  painter: _BarPainter(
                                    SportLook.fill(t, s.kind),
                                    t.bgRaised,
                                    planned: !s.done,
                                    known: s.strain != null,
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ),
            Container(
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: selected ? t.inkPrimary : t.lineHair,
            ),
            const SizedBox(height: Space.x4),
            Container(
              height: MediaQuery.textScalerOf(context).scale(22),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: today ? t.inkPrimary : null,
                borderRadius: BorderRadius.circular(Radii.chip),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _names[day.weekday - 1],
                  style: RunSoloType.label13.copyWith(
                    color: today ? t.bgRaised : t.inkPrimary,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(18),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  kinds.isEmpty
                      ? (gone != null ? 'Moved' : '–')
                      : kinds.length == 1
                      ? SportLook.word(kinds.single)
                      : '${kinds.length} sports',
                  style: RunSoloType.micro11.copyWith(color: t.inkSecondary),
                ),
              ),
            ),
            SizedBox(
              height: 18,
              child: done
                  ? LaneIcon(LaneIcons.check, size: 16, color: t.semFaster)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Solid when done; striped with an outline when planned; only the outline
/// when nobody knows how much it is.
class _BarPainter extends CustomPainter {
  const _BarPainter(
    this.colour,
    this.ground, {
    required this.planned,
    required this.known,
  });
  final Color colour, ground;
  final bool planned, known;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: const Radius.circular(5),
      topRight: const Radius.circular(5),
    );
    if (!planned && known) {
      canvas.drawRRect(r, Paint()..color = colour);
      return;
    }
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);
    if (known) {
      final p = Paint()
        ..color = colour
        ..strokeWidth = 2.5;
      for (var x = -size.height; x < size.width; x += 7) {
        canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
      }
    }
    canvas.restore();
    canvas.drawRRect(
      r.deflate(0.75),
      Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.colour != colour ||
      old.ground != ground ||
      old.planned != planned ||
      old.known != known;
}

class _GhostBar extends StatelessWidget {
  const _GhostBar({required this.height, required this.ink});
  final double height;
  final Color ink;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: height,
    child: CustomPaint(
      painter: _DashPainter(ink),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('Was', style: RunSoloType.label13.copyWith(color: ink)),
          ),
        ),
      ),
    ),
  );
}

class _DashPainter extends CustomPainter {
  const _DashPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          const Radius.circular(5),
        ),
      );
    final p = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 7) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), p);
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.ink != ink;
}

/// The arrow from the day a run left to the day it went to.
class _MovePainter extends CustomPainter {
  const _MovePainter(this.moves, this.ink);
  final List<({int from, int to})> moves;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final w = size.width / 7, base = size.height - 2;
    for (final m in moves) {
      final a = (m.from + 0.5) * w, b = (m.to + 0.5) * w;
      canvas.drawCircle(Offset(a, base), 3, Paint()..color = ink);
      canvas.drawPath(
        Path()
          ..moveTo(a, base)
          ..cubicTo(a, -4, b, -4, b, base),
        p,
      );
      canvas.drawPath(
        Path()
          ..moveTo(b - 5, base - 6)
          ..lineTo(b, base)
          ..lineTo(b + 5, base - 6),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_MovePainter old) =>
      old.ink != ink || old.moves.toString() != moves.toString();
}

class _DayCard extends StatelessWidget {
  const _DayCard({
    required this.day,
    required this.today,
    required this.sessions,
    required this.title,
    required this.ranHere,
    required this.next,
    required this.onEdit,
  });

  final DateTime day, today;
  final List<TrainingSession> sessions;
  final String Function(TrainingSession) title;
  final bool ranHere;

  /// "Sat 26 Sep, Tempo".
  final String? next;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final next = this.next;
    final unsent = ranHere && !sessions.any((s) => s.kind == 'run' && s.done);
    return SectionCard(
      key: const ValueKey('coach-week-day'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            day == today ? 'Today, ${Fmt.dayDate(day)}' : Fmt.dayDate(day),
            key: const ValueKey('coach-week-day-title'),
            style: RunSoloType.body17.copyWith(
              color: t.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (unsent) ...[
            const SizedBox(height: Space.x4),
            Text(
              'A run of this day is on this phone, but not in these figures.',
              key: const ValueKey('coach-week-unsent'),
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          ],
          if (sessions.isEmpty && !unsent) ...[
            const SizedBox(height: Space.x4),
            Text(
              day.isBefore(today) ? 'Nothing recorded.' : 'No run planned.',
              style: RunSoloType.body15.copyWith(color: t.inkSecondary),
            ),
          ],
          for (final s in sessions) ...[
            const SizedBox(height: Space.x8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SportDot(kind: s.kind),
                ),
                const SizedBox(width: Space.x8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${title(s)}, ${s.done ? 'done' : 'planned'}',
                        style: RunSoloType.body15.copyWith(
                          color: t.inkPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        s.strain == null
                            ? 'How long it takes is not known, so no strain.'
                            : [
                                if (s.minutes != null)
                                  '${s.done ? '' : 'about '}'
                                      '${SportLook.time(s.minutes!)}',
                                '${SportLook.strain(s.strain!)} strain'
                                    '${s.estimated ? ', estimated' : ''}',
                              ].join(' · '),
                        style: small,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          if (onEdit != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('coach-week-edit'),
                style: TextButton.styleFrom(
                  foregroundColor: t.inkPrimary,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: onEdit,
                child: const Text("Change this day's check-in"),
              ),
            ),
          if (next != null) ...[
            const SizedBox(height: Space.x12),
            Divider(height: 1, color: t.lineHair),
            const SizedBox(height: Space.x12),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'Up next: ',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: next),
                ],
              ),
              key: const ValueKey('coach-week-next'),
              style: RunSoloType.body15.copyWith(color: t.inkPrimary),
            ),
          ],
        ],
      ),
    );
  }
}

class _MoveCard extends StatelessWidget {
  const _MoveCard({
    super.key,
    required this.title,
    required this.date,
    required this.from,
    required this.now,
    this.child,
  });
  final String title;
  final DateTime date, now;
  final DateTime? from;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final from = this.from;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            from == null
                ? 'Changed by your coach'
                : 'Moved from ${Fmt.dayDate(from)}',
            style: RunSoloType.label13.copyWith(color: t.inkSecondary),
          ),
          Text(
            '${CoachNextCard.dayWords(date, now)}: $title',
            style: RunSoloType.body17.copyWith(
              color: t.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          ?child,
        ],
      ),
    );
  }
}
