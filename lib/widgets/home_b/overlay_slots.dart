import 'package:flutter/material.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../../state/overlay_host.dart';
import '../../theme/theme.dart';

/// The three overlay pieces on Home. Each builds nothing at all (no gap)
/// unless the server offers the overlay, the runner switched it on and a
/// version-1 reply is held; with it off Home is exactly as before.
enum OverlayPart { checkin, week, health }

class OverlayHomeSlot extends StatelessWidget {
  const OverlayHomeSlot({super.key, required this.host, required this.part});

  final OverlayHost host;
  final OverlayPart part;

  /// Whether the overlay holds this week's plan: its strip shows and Home's
  /// own does not. An older reply (offline since last week) leaves Home's.
  static bool hasWeek(OverlayHost? host) {
    if (host == null || !host.on || !host.overlay.visible) return false;
    final monday = host.overlay.snapshot?.week?.monday;
    if (monday == null) return false;
    final today = host.overlay.today;
    final now = DateTime(
      today.year,
      today.month,
      today.day - today.weekday + 1,
    );
    return monday.year == now.year &&
        monday.month == now.month &&
        monday.day == now.day;
  }

  @override
  Widget build(BuildContext context) {
    final c = host.overlay;
    return ListenableBuilder(
      listenable: Listenable.merge([host, c]),
      builder: (context, _) {
        if (!host.on || !c.visible) return const SizedBox.shrink();
        final child = switch (part) {
          OverlayPart.checkin =>
            CheckinCard.shows(c) ? CheckinCard(controller: c) : null,
          OverlayPart.week => hasWeek(host) ? WeekStrip(controller: c) : null,
          OverlayPart.health => HealthAgeTile(controller: c),
        };
        if (child == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: Space.x16),
          child: child,
        );
      },
    );
  }
}
