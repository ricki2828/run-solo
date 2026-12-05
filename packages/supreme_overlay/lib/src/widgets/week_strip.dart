import 'package:flutter/material.dart';

import '../model/habits.dart';
import '../model/week.dart';
import '../overlay_controller.dart';
import '../theme/overlay_theme.dart';
import '../util/days.dart';

/// Seven dots Monday to Sunday, coloured by what is planned, today ringed,
/// the three habit dots beneath each past day, and the sessions still to
/// come as words. Says "As of ..." while it shows the cached copy.
class WeekStrip extends StatelessWidget {
  const WeekStrip({super.key, required this.controller});

  final OverlayController controller;

  /// The Monday of the week to show: the server's, else the phone's.
  static DateTime mondayOf(OverlayController c) {
    final w = c.snapshot?.week;
    if (w != null) return w.monday;
    final t = c.today;
    return addDays(t, 1 - t.weekday);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.visible) return const SizedBox.shrink();
        final th = OverlayTheme.of(context);
        final monday = mondayOf(controller);
        final today = controller.today;
        final week = controller.snapshot?.week;
        final days = [for (var i = 0; i < 7; i++) addDays(monday, i)];
        final coming = [
          for (final s in (week?.slots ?? const <WeekSlot>[]))
            if (!s.date.isBefore(today) &&
                s.kind != SlotKind.rest &&
                s.state != SlotState.skipped &&
                s.state != SlotState.done)
              s,
        ]..sort((a, b) => a.date.compareTo(b.date));
        final at = controller.fetchedAt;
        return Container(
          key: const ValueKey('overlay-week-strip'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: th.surface,
            border: Border.all(color: th.hair),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text('THIS WEEK', style: th.micro),
                  const Spacer(),
                  if (controller.isCached && at != null)
                    Text(
                      'As of ${dayWords(at.toLocal())}',
                      key: const ValueKey('overlay-as-of'),
                      style: th.label,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final d in days)
                    Expanded(
                      child: _DayCell(
                        controller: controller,
                        day: d,
                        slots: week?.slotsOn(d) ?? const [],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (coming.isEmpty)
                Text(
                  'Nothing planned for the rest of the week.',
                  style: th.label,
                )
              else
                for (final s in coming.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: th.kindColor(s.kind),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          s.date == today ? 'Today' : dayWords(s.date),
                          style: th.label.copyWith(color: th.ink),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.size.isEmpty ? s.title : '${s.title}, ${s.size}',
                            overflow: TextOverflow.ellipsis,
                            style: th.label,
                          ),
                        ),
                      ],
                    ),
                  ),
              if (coming.length > 3)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('+ ${coming.length - 3} more', style: th.label),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.controller,
    required this.day,
    required this.slots,
  });

  final OverlayController controller;
  final DateTime day;
  final List<WeekSlot> slots;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    final isToday = day == controller.today;
    final past = day.isBefore(controller.today);
    final editable = controller.isEditable(day);
    final shown = slots.take(2).toList();
    return Semantics(
      button: editable,
      label: '${dayWords(day)}${slots.isEmpty ? '' : ', ${slots.first.title}'}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('overlay-day-${dayKey(day)}'),
        onTap: editable
            ? () => controller.editingDay = controller.editingDay == day
                  ? null
                  : day
            : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Text(
                weekdayLetter(day),
                style: th.label.copyWith(
                  fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
                  color: isToday ? th.ink : th.inkSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                key: isToday ? const ValueKey('overlay-today-ring') : null,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isToday ? th.todayRing : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: SizedBox(
                  height: 22,
                  child: shown.isEmpty
                      ? _SlotDot(
                          color: th.kindRest,
                          state: SlotState.planned,
                          size: 10,
                          hollow: true,
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final s in shown)
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: shown.length > 1 ? 1 : 0,
                                ),
                                child: _SlotDot(
                                  color: th.kindColor(s.kind),
                                  state: s.state,
                                  size: shown.length > 1 ? 11 : 20,
                                  hollow: s.kind == SlotKind.rest,
                                ),
                              ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final r in HabitRow.values)
                    if (past)
                      _HabitDot(
                        key: ValueKey('overlay-habit-${dayKey(day)}-${r.wire}'),
                        row: r,
                        value: controller.valueOf(day, r),
                        show: editable || controller.valueOf(day, r) != null,
                      ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SlotDot extends StatelessWidget {
  const _SlotDot({
    required this.color,
    required this.state,
    required this.size,
    this.hollow = false,
  });

  final Color color;
  final SlotState state;
  final double size;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    final done = state == SlotState.done;
    final dim = state == SlotState.skipped || state == SlotState.moved;
    final c = dim ? color.withValues(alpha: 0.4) : color;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        // Planned: the kind's colour as a ring with a pale fill. Done: solid.
        color: hollow
            ? Colors.transparent
            : done
            ? c
            : c.withValues(alpha: 0.28),
        border: Border.all(color: hollow ? th.hair : c, width: 2),
      ),
    );
  }
}

class _HabitDot extends StatelessWidget {
  const _HabitDot({
    super.key,
    required this.row,
    required this.value,
    required this.show,
  });

  final HabitRow row;
  final String? value;
  final bool show;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    final c = switch (value) {
      'yes' || 'none' => th.habitGood,
      'few' => th.habitMid,
      'no' || 'lot' => th.habitBad,
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1.5),
      child: Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: show ? c : Colors.transparent,
          border: show && c == null ? Border.all(color: th.inkMuted) : null,
        ),
      ),
    );
  }
}
