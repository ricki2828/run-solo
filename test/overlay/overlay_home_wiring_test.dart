import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/home_screen.dart';

import '../helpers.dart';
import 'overlay_support.dart';

/// Home hands its runs to the week plan: a run no plan session counts must
/// reach the server, not only the plan's own slots.
void main() {
  testWidgets('Home sends this week\'s unmatched runs with the plan', (
    tester,
  ) async {
    late final OverlayRig rig;
    await tester.runAsync(() async {
      rig = await overlayRig(switchedOn: true, memoryStore: true);
    });
    addTearDown(rig.dispose);
    // Six runs on Tuesday: more than the week's three sessions can count.
    await pumpApp(
      tester,
      fakeServices(
        companion: rig.companion,
        overlay: rig.host,
        plan: engine.BlockPlanner.build(
          lane: engine.IdentityLane.aerobic,
          perWeek: 3,
          start: DateTime(2026, 9, 14),
        ),
        runs: [
          for (var i = 0; i < 6; i++)
            summary(
              id: 'tue$i',
              mode: RecordMode.free,
              start: DateTime(2026, 9, 22, 6 + i),
            ),
        ],
      ),
      home: HomeScreen(now: now),
    );
    List<Object?> sent() => [
      for (final put in rig.server.to('PUT', '/v1/overlay/week-plan'))
        for (final s
            in (jsonDecode(utf8.decode(put.body!)) as Map)['slots'] as List)
          (s as Map)['slot_id'],
    ];
    for (var i = 0; i < 100 && sent().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(sent(), contains('r20260922'));
  });
}
