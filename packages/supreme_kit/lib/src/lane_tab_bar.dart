import 'package:flutter/material.dart';

import 'haptics.dart';
import 'icon.dart';
import 'icon_data.dart';
import 'look.dart';

@immutable
class LaneTab {
  const LaneTab(this.icon, this.label);
  final SupremeIconData icon;
  final String label;
}

/// The bottom tabs. The tab at [index] has its inner lane and its word in the
/// accent; when it is selected that lane runs one lap first.
class LaneTabBar extends StatelessWidget {
  const LaneTabBar({
    super.key,
    required this.tabs,
    required this.index,
    required this.onSelect,
    this.look,
  });

  final List<LaneTab> tabs;
  final int index;

  /// Called for the selected tab too (scroll to top); only a new tab buzzes.
  final ValueChanged<int> onSelect;
  final KitLook? look;

  @override
  Widget build(BuildContext context) {
    final look = this.look ?? KitLook.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(
          children: [
            for (var i = 0; i < tabs.length; i++)
              Expanded(child: _tab(look, i)),
          ],
        ),
      ),
    );
  }

  void _select(int i) {
    if (i != index) SupremeHaptics.tick();
    onSelect(i);
  }

  Widget _tab(KitLook look, int i) {
    final on = i == index;
    return Semantics(
      container: true,
      button: true,
      selected: on,
      label: tabs[i].label,
      excludeSemantics: true,
      onTap: () => _select(i),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => _select(i),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SupremeIconLap(
                tabs[i].icon,
                on: on,
                size: 28,
                color: on ? look.ink : look.inkQuiet,
                accent: look.accent,
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  tabs[i].label,
                  style: look.bodyAt(
                    13,
                    16,
                    color: on ? look.accent : look.inkQuiet,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
