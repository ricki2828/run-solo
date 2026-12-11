import 'package:flutter/material.dart';

import '../app/services.dart';
import '../theme/ledger_tokens.dart';
import '../theme/supreme.dart';
import '../theme/theme.dart';

/// "True pace | Actual" on the boards: which figure ranks them. One
/// remembered choice for every board (`AppSettings.boardsActual`); a board
/// where the two are the same does not show it.
class BoardPaceSwitch extends StatelessWidget {
  const BoardPaceSwitch({super.key, this.onChanged});

  /// After the choice is saved: the screen redraws on it.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final settings = AppServices.of(context).settings;
    final value = settings.settings.boardsActual;
    return Padding(
      key: const ValueKey('board-pace-switch'),
      padding: const EdgeInsets.only(bottom: Space.x16),
      child: Row(
        children: [
          for (final (actual, text) in const [
            (false, 'True pace'),
            (true, 'Actual'),
          ]) ...[
            if (actual) const SizedBox(width: Space.x8),
            Expanded(
              child: Semantics(
                button: true,
                selected: actual == value,
                child: InkWell(
                  key: ValueKey('board-pace-${actual ? 'actual' : 'true'}'),
                  borderRadius: SupremeTheme.pill(context, Radii.chip),
                  onTap: () {
                    if (actual == value) return;
                    settings.update((s) => s.copyWith(boardsActual: actual));
                    onChanged?.call();
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: actual == value ? t.inkPrimary : t.bgRaised,
                      borderRadius: SupremeTheme.pill(context, Radii.chip),
                      border: onLedger(t)
                          ? null
                          : Border.all(color: t.lineHair),
                    ),
                    child: Text(
                      text,
                      style: RunSoloType.label13.copyWith(
                        fontSize: 15,
                        color: actual == value ? t.bgBase : t.inkPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
