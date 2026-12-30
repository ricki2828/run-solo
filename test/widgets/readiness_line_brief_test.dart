import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/hs_brief.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/widgets/readiness_line.dart';
import 'package:run_solo/widgets/rebuild_at_midnight.dart';

import '../helpers.dart';

RunSummary _run(String id, int daysAgo, int rest) => RunSummary(
  id: id,
  mode: RecordMode.free,
  start: now().subtract(Duration(days: daysAgo)),
  durationMs: 1800000,
  distanceM: 5000,
  laps: 0,
  row: IndexRow(lapCount: 0, restingHrBpm: rest),
);

HsBrief _brief(Map<Object?, Object?> extra) => parseHsBrief({
  'ok': true,
  'v': 1,
  'as_of': now().millisecondsSinceEpoch ~/ 1000 - 3600,
  'derive_version': 142,
  ...extra,
})!;

void main() {
  // Strap runs that on their own give "Recovered: resting HR normal".
  final runs = [
    _run('a', 0, 55),
    _run('b', 2, 54),
    _run('c', 4, 56),
    _run('d', 6, 55),
  ];

  Future<void> pump(
    WidgetTester tester,
    HsBrief? brief,
    List<RunSummary> r,
  ) async {
    await pumpApp(
      tester,
      fakeServices(runs: r),
      home: Scaffold(
        body: ReadinessLine(runs: r, now: now(), brief: brief),
      ),
    );
    await pumpTimes(tester, 4);
  }

  String? line(WidgetTester tester) => tester
      .widgetList<Text>(find.byKey(const ValueKey('readiness-line')))
      .map((t) => t.data)
      .firstOrNull;

  testWidgets('no brief: the strap-run line, unchanged', (tester) async {
    await pump(tester, null, runs);
    expect(line(tester), 'Recovered: resting HR normal');
  });

  testWidgets('fresh brief wins over the strap-run guess', (tester) async {
    await pump(
      tester,
      _brief({'recovery_pct': 84, 'hrv_delta_pct': 9.0, 'sleep_min': 462}),
      runs,
    );
    expect(line(tester), 'Recovery 84%, HRV up 9%, slept 7h 42m');
  });

  testWidgets("left open over midnight, yesterday's line goes", (tester) async {
    final n = now().toLocal();
    var clock = DateTime(n.year, n.month, n.day, 23, 59);
    final b = parseHsBrief({
      'ok': true,
      'v': 1,
      'as_of': clock.millisecondsSinceEpoch ~/ 1000 - 3600,
      'derive_version': 142,
      'recovery_pct': 34,
      'readiness_day': clock.toIso8601String().substring(0, 10),
    });
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: RebuildAtMidnight(
          now: () => clock,
          builder: (_) => ReadinessLine(runs: const [], now: clock, brief: b),
        ),
      ),
    );
    await pumpTimes(tester, 4);
    expect(line(tester), 'Take it easy: recovery 34%');
    clock = clock.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(line(tester), isNull);
  });

  testWidgets('brief shows even with no strap runs at all', (tester) async {
    await pump(tester, _brief({'recovery_pct': 34}), const []);
    expect(line(tester), 'Take it easy: recovery 34%');
  });

  testWidgets('brief with nothing readiness-shaped falls back', (tester) async {
    await pump(tester, _brief({'strain_today': 4.2}), runs);
    expect(line(tester), 'Recovered: resting HR normal');
  });

  testWidgets('a brief that went stale while on screen is not shown', (
    tester,
  ) async {
    final old = parseHsBrief({
      'ok': true,
      'v': 1,
      'as_of': now().millisecondsSinceEpoch ~/ 1000 - 19 * 3600,
      'derive_version': 142,
      'recovery_pct': 84,
    })!;
    await pump(tester, old, runs);
    expect(line(tester), 'Recovered: resting HR normal');
  });

  testWidgets('the (i) says where the numbers came from', (tester) async {
    await pump(tester, _brief({'recovery_pct': 84}), runs);
    await tester.tap(find.byKey(const ValueKey('readiness-info')));
    await pumpTimes(tester, 2);
    expect(find.textContaining('Health Supreme'), findsOneWidget);
  });
}
