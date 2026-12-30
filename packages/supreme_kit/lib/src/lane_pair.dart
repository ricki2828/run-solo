import 'package:flutter/widgets.dart';

/// Two level lanes, [level] of their width from the left: the drain under a
/// rest clock, the home straight, a session done.
class LanePair extends StatelessWidget {
  const LanePair({
    super.key,
    required this.color,
    this.lane = 6,
    this.gap = 4,
    this.level = 1,
  });

  final Color color;
  final double lane;
  final double gap;
  final double level;

  @override
  Widget build(BuildContext context) {
    final line = SizedBox(
      width: double.infinity,
      height: lane,
      child: ColoredBox(color: color),
    );
    return Transform.scale(
      scaleX: level,
      scaleY: 1,
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          line,
          SizedBox(height: gap),
          line,
        ],
      ),
    );
  }
}
