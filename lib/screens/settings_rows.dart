/// The Ledger settings pieces: grouped cards of rows, and the sheets that
/// hold the words which no longer sit under a row.
library;

import 'package:flutter/material.dart';

import '../platform/gateway.dart' show Units;
import '../theme/ledger_tokens.dart';
import '../theme/theme.dart';
import '../widgets/chrome.dart';

/// A scrolling bottom sheet in the app's sheet style.
Future<void> showSettingsSheet(BuildContext context, Widget child) {
  final t = Theme.of(context).extension<RunSoloTokens>()!;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: t.bgRaised,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
    ),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          Space.screenGutter,
          Space.x24,
          Space.screenGutter,
          Space.x24 + MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: child,
      ),
    ),
  );
}

/// What a row or switch means, on request.
Future<void> showSettingsDetail(
  BuildContext context,
  String title,
  String text, {
  Key? textKey,
}) {
  final t = Theme.of(context).extension<RunSoloTokens>()!;
  return showSettingsSheet(
    context,
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RunSheetHeader(title: title.toUpperCase()),
        const SizedBox(height: Space.x12),
        Text(
          text,
          key: textKey,
          style: RunSoloType.body15.copyWith(color: t.inkSecondary),
        ),
      ],
    ),
  );
}

/// A kicker over one card of rows.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup(this.title, this.children, {super.key});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final rows = [
      for (final c in children)
        if (c is! SizedBox) c,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Space.x24, bottom: Space.x8),
          // Its own header node: not merged with the card under it.
          // Aligned so the node hugs the word: a full-width node makes the
          // contrast check sample blended edge pixels instead of the ink.
          child: Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              container: true,
              header: true,
              // The spec's kicker: 12/16, 700, 1.2 tracking, text3.
              child: Text(
                title.toUpperCase(),
                style: RunSoloType.micro11.copyWith(
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: t.inkMuted,
                ),
              ),
            ),
          ),
        ),
        Material(
          color: t.bgRaised,
          borderRadius: BorderRadius.circular(Ledger.radiusCard),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, row) in rows.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: t.lineHair),
                row,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A menu row: label, value, chevron.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.valueColor,
    this.inset = true,
  });
  final String label;
  final String value;
  final VoidCallback? onTap;
  final Color? valueColor;

  /// False inside a sheet, which has its own side padding.
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Semantics(
      button: onTap != null,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Ledger.rowMin),
          padding: EdgeInsets.symmetric(
            horizontal: inset ? Ledger.cardPad : 0,
            vertical: Space.x8,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: RunSoloType.body17.copyWith(
                    color: onTap == null ? t.inkDisabled : t.inkPrimary,
                  ),
                ),
              ),
              if (value.isNotEmpty) ...[
                const SizedBox(width: Space.x12),
                // Takes only its own width (capped), so it sits by the
                // chevron and the label keeps the rest.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.4,
                  ),
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: RunSoloType.label13.copyWith(
                      color: valueColor ?? t.inkSecondary,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: Space.x8),
              Icon(
                Icons.chevron_right,
                size: 20,
                color: onTap == null ? t.inkDisabled : t.inkSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A warning that must be seen without a tap (something is not working).
class SettingsNotice extends StatelessWidget {
  const SettingsNotice(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Ledger.cardPad,
        vertical: Space.x12,
      ),
      child: Text(text, style: RunSoloType.label13.copyWith(color: t.semWarn)),
    );
  }
}

/// km | mi, both visible.
class SettingsUnitsRow extends StatelessWidget {
  const SettingsUnitsRow({
    super.key,
    required this.units,
    required this.onChanged,
  });
  final Units units;
  final ValueChanged<Units> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    Widget side(Units u, String label) {
      final on = u == units;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          key: ValueKey('units-$label'),
          borderRadius: BorderRadius.circular(Ledger.radiusChip),
          onTap: () => onChanged(u),
          child: Container(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 48),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? t.inkPrimary : t.bgSunken,
              borderRadius: BorderRadius.circular(Ledger.radiusChip),
            ),
            child: Text(
              label,
              style: RunSoloType.body15.copyWith(
                color: on ? t.bgBase : t.inkSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Ledger.cardPad,
        vertical: Space.x4,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Units',
              style: RunSoloType.body17.copyWith(color: t.inkPrimary),
            ),
          ),
          side(Units.km, 'km'),
          const SizedBox(width: Space.x4),
          side(Units.mi, 'mi'),
        ],
      ),
    );
  }
}

/// An instant on/off. When it cannot be switched it is a row saying what is
/// missing instead of a dead switch.
class SettingsToggle extends StatelessWidget {
  const SettingsToggle({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.detail,
    this.needs,
    this.needsDetail,
  });
  final String label;
  final bool value;

  /// Null means it cannot be switched now.
  final ValueChanged<bool>? onChanged;

  /// What it does, opened from the label.
  final String? detail;

  /// The row's value while it cannot be switched.
  final String? needs;

  /// The longer why, opened from that row.
  final String? needsDetail;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<RunSoloTokens>()!;
    final change = onChanged;
    if (change == null) {
      final why = needsDetail ?? detail;
      return SettingsRow(
        label: label,
        value: needs ?? '',
        onTap: why == null
            ? null
            : () => showSettingsDetail(context, label, why),
      );
    }
    final about = detail;
    return Container(
      constraints: const BoxConstraints(minHeight: Ledger.rowMin),
      padding: const EdgeInsets.only(right: Space.x12),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: about == null ? null : ValueKey('about-$label'),
              onTap: about == null
                  ? null
                  : () => showSettingsDetail(context, label, about),
              child: Container(
                constraints: const BoxConstraints(minHeight: Ledger.rowMin),
                padding: const EdgeInsets.symmetric(
                  horizontal: Ledger.cardPad,
                  vertical: Space.x8,
                ),
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        style: RunSoloType.body17.copyWith(color: t.inkPrimary),
                      ),
                    ),
                    if (about != null) ...[
                      const SizedBox(width: Space.x8),
                      Icon(Icons.info_outline, size: 18, color: t.inkSecondary),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Semantics(
            label: label,
            child: Switch(
              key: ValueKey('switch-$label'),
              value: value,
              onChanged: change,
              activeThumbColor: t.bgBase,
              activeTrackColor: t.inkPrimary,
              inactiveThumbColor: t.inkSecondary,
              inactiveTrackColor: t.bgRaised,
            ),
          ),
        ],
      ),
    );
  }
}
