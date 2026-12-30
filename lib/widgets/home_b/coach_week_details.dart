import 'package:flutter/material.dart';

import '../../state/companion.dart';
import '../../state/training_week.dart';
import '../../theme/theme.dart';
import '../section_card.dart';
import 'coach_week_card.dart';

/// The page behind "Details" on Home's week: the strain by sport and how it is
/// measured, and what the week took the place of on Home: the coach's last
/// note, the streak with its pause, and the way to a plan.
Future<void> showCoachWeekDetails(
  BuildContext context, {
  required TrainingWeek week,
  required Widget Function(BuildContext sheet) streak,
  CoachLine? line,
  VoidCallback? onBuildPlan,
}) {
  final t = Theme.of(context).extension<RunSoloTokens>()!;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: t.bgBase,
    builder: (sheet) => SingleChildScrollView(
      key: const ValueKey('coach-week-sheet'),
      padding: const EdgeInsets.fromLTRB(
        Space.screenGutter,
        0,
        Space.screenGutter,
        Space.x24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(child: _Split(week: week)),
          if (line != null) ...[
            const SizedBox(height: Space.x12),
            SectionCard(
              key: const ValueKey('coach-week-line'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'YOUR COACH SAID',
                    style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
                  ),
                  const SizedBox(height: Space.x4),
                  Text(
                    line.headline,
                    style: RunSoloType.body15.copyWith(
                      color: t.inkPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (line.body != null)
                    Text(
                      line.body!,
                      style: RunSoloType.body15.copyWith(color: t.inkSecondary),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: Space.x12),
          SectionCard(child: streak(sheet)),
          if (onBuildPlan != null) ...[
            const SizedBox(height: Space.x8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('coach-week-plan'),
                style: TextButton.styleFrom(
                  foregroundColor: t.inkPrimary,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  onBuildPlan();
                },
                child: const Text('Build a plan ›'),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _Split extends StatelessWidget {
  const _Split({required this.week});
  final TrainingWeek week;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final small = RunSoloType.label13.copyWith(color: t.inkSecondary);
    final figure = RunSoloType.heading19.copyWith(color: t.inkPrimary);
    TableRow row(Widget name, String done, String planned, TextStyle style) =>
        TableRow(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.x8),
              child: name,
            ),
            for (final v in [done, planned])
              Text(v, textAlign: TextAlign.right, style: style),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'STRAIN BY SPORT',
          style: RunSoloType.kicker.copyWith(color: t.inkSecondary),
        ),
        Table(
          columnWidths: const {
            0: FlexColumnWidth(2),
            1: FlexColumnWidth(),
            2: FlexColumnWidth(),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            row(Text('Sport', style: small), 'Done', 'Planned', small),
            for (final s in week.split)
              row(
                Row(
                  children: [
                    SportDot(kind: s.kind),
                    const SizedBox(width: Space.x8),
                    Flexible(
                      child: Text(
                        SportLook.word(s.kind),
                        style: RunSoloType.body15.copyWith(color: t.inkPrimary),
                      ),
                    ),
                  ],
                ),
                SportLook.strain(s.done),
                week.sessions.any(
                      (x) => x.kind == s.kind && !x.done && x.strain == null,
                    )
                    ? 'not known'
                    : SportLook.strain(s.planned),
                figure,
              ),
            row(
              Text(
                'All',
                style: RunSoloType.body15.copyWith(
                  color: t.inkPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SportLook.strain(week.doneStrain),
              week.plannedUnknown
                  ? 'not known'
                  : SportLook.strain(week.plannedStrain),
              figure,
            ),
          ],
        ),
        const SizedBox(height: Space.x8),
        Text(
          'Strain goes from 0 to 21 for one session, and is the one scale '
          'every sport has. An estimated figure is only the time times a fixed '
          'rate for that sport, not how hard it felt or your heart rate. It is '
          'not the load on your run pages, so the two do not add up.',
          key: const ValueKey('coach-week-how'),
          style: small,
        ),
        const SizedBox(height: Space.x8),
        Text(
          'Gym sessions show once they are done: the days you plan in Gym are '
          'not sent here.',
          style: small,
        ),
      ],
    );
  }
}
