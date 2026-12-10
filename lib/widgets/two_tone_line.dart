import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// The lead-ins of Home's plan line; everything else is a fact.
final RegExp _quietParts = RegExp(r'^This week: | · Next(?: week)?: ');

/// Readable grey, 4.9:1 on a white card (Ricki, 10-Dec).
const Color _quiet = Color(0xFF6B7080);

/// One sentence in two tones (spec v2.1 section 10): the facts in full ink,
/// the words between them in grey.
class TwoToneLine extends StatelessWidget {
  const TwoToneLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _quietParts.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      spans.add(
        TextSpan(
          text: m[0],
          style: const TextStyle(color: _quiet, fontWeight: FontWeight.w500),
        ),
      );
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(
      TextSpan(children: spans),
      style: RunSoloType.body17.copyWith(
        color: t.inkPrimary,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
