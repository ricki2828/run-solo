import 'dart:async';

import 'package:flutter/widgets.dart';

/// Rebuilds [builder] when the local day turns, and on resume (timers can be
/// late after a sleep): for a line that is only true on its own day.
class RebuildAtMidnight extends StatefulWidget {
  const RebuildAtMidnight({
    super.key,
    required this.now,
    required this.builder,
  });

  final DateTime Function() now;
  final WidgetBuilder builder;

  @override
  State<RebuildAtMidnight> createState() => _RebuildAtMidnightState();
}

class _RebuildAtMidnightState extends State<RebuildAtMidnight>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    final n = widget.now().toLocal();
    final next = DateTime(n.year, n.month, n.day + 1);
    _timer = Timer(next.difference(n), _turn);
  }

  void _turn() {
    if (!mounted) return;
    setState(() {});
    _arm();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _turn();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
