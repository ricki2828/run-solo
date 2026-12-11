import 'package:flutter/material.dart';

import '../../state/overlay_host.dart';

/// Health Supreme's score on Home. Stub: the behaviour follows the tests.
class HealthScoreChip extends StatelessWidget {
  const HealthScoreChip({super.key, required this.host, required this.now});

  final OverlayHost host;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([host, host.overlay]),
    builder: (context, _) {
      final p = host.overlay.snapshot?.progress;
      if (p == null) return const SizedBox.shrink();
      return Text('${p.score}', key: const ValueKey('health-score-chip'));
    },
  );
}
