import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// The breakdown line on run detail, with the honest caveat: hills and heat
/// are estimates.
class TruePaceBreakdown extends StatelessWidget {
  const TruePaceBreakdown({super.key, required this.line});
  final String line;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Column(
      key: const ValueKey('true-pace-breakdown'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(line, style: RunSoloType.body15.copyWith(color: t.inkPrimary)),
        const SizedBox(height: Space.x4),
        Text(
          'Hills and heat are estimates.',
          style: RunSoloType.label13.copyWith(color: t.inkSecondary),
        ),
      ],
    );
  }
}
