import 'package:flutter/material.dart';

import '../model/habits.dart';
import '../overlay_controller.dart';
import '../theme/overlay_theme.dart';
import '../util/days.dart';

/// The daily check-in about yesterday: three rows of chips. Every tap saves
/// its row at once (no Save button). When all three have an answer the card
/// goes away and the answers show as dots on that day in the week strip; tap
/// a day there to open the card for it again.
class CheckinCard extends StatelessWidget {
  const CheckinCard({super.key, required this.controller});

  final OverlayController controller;

  static const List<
    ({HabitRow row, String label, List<(String, String)> chips})
  >
  rows = [
    (
      row: HabitRow.food,
      label: 'Ate healthy',
      chips: [('yes', 'Yes'), ('no', 'No')],
    ),
    (
      row: HabitRow.sleep,
      label: 'Enough sleep',
      chips: [('yes', 'Yes'), ('no', 'No')],
    ),
    (
      row: HabitRow.alcohol,
      label: 'Alcohol',
      chips: [('none', 'None'), ('few', 'A few'), ('lot', 'A lot')],
    ),
  ];

  /// Whether the card shows: yesterday still has a gap, or the runner opened
  /// a day from the strip.
  static bool shows(OverlayController c) =>
      c.visible &&
      (c.editingDay != null ||
          (c.isEditable(c.yesterday) && !c.dayComplete(c.yesterday)));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!shows(controller)) return const SizedBox.shrink();
        final th = OverlayTheme.of(context);
        final day = controller.editingDay ?? controller.yesterday;
        final isYesterday = day == controller.yesterday;
        return Container(
          key: const ValueKey('overlay-checkin-card'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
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
                  Expanded(
                    child: Text(
                      isYesterday
                          ? 'YESTERDAY · ${dayWords(day).toUpperCase()}'
                          : dayWords(day).toUpperCase(),
                      key: const ValueKey('overlay-checkin-title'),
                      style: th.micro,
                    ),
                  ),
                  if (controller.editingDay != null)
                    TextButton(
                      key: const ValueKey('overlay-checkin-close'),
                      onPressed: () => controller.editingDay = null,
                      child: Text('Done', style: th.label),
                    ),
                ],
              ),
              for (final r in rows)
                _Row(controller: controller, day: day, r: r),
              if (controller.nextRetryAt != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Kept on this phone. It will send when your server is '
                    'reachable.',
                    key: const ValueKey('overlay-checkin-waiting'),
                    style: th.label,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.controller, required this.day, required this.r});

  final OverlayController controller;
  final DateTime day;
  final ({HabitRow row, String label, List<(String, String)> chips}) r;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    final current = controller.valueOf(day, r.row);
    final failed = controller.notSaved(day, r.row);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      // Label left, chips right. When both don't fit (narrow phone, large
      // text) the chips take their own line: a word is never split.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(r.label, style: th.body),
              if (failed)
                Text(
                  'Not saved',
                  key: ValueKey('overlay-not-saved-${r.row.wire}'),
                  style: th.label.copyWith(color: th.habitBad),
                ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (value, text) in r.chips)
                _Chip(
                  key: ValueKey('overlay-chip-${r.row.wire}-$value'),
                  text: text,
                  selected: current == value,
                  onTap: () => controller.setHabit(
                    day,
                    r.row,
                    current == value ? null : value,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final th = OverlayTheme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: text,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? th.accent : th.surfaceSunken,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? th.accent : th.hair),
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              text,
              style: th.label.copyWith(
                color: selected ? th.onAccent : th.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
