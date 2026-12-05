import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

/// The default week now carries the runs already done this week as `done`
/// run slots (Home's week strip drew run days as empty). The server test
/// suite pins this file to what the server sends; here it must parse into
/// solid run dots on the runs' days.
void main() {
  test('done run slots from the default week parse', () {
    final file = File(
      'companion-server/tests/fixtures/overlay_done_runs_week.json',
    );
    final w = WeekPlan.fromJson(jsonDecode(file.readAsStringSync()))!;
    expect(w.source, 'default');
    expect(w.monday, DateTime(2026, 3, 9));
    expect(w.slots.map((s) => (s.kind, s.state)), [
      (SlotKind.run, SlotState.done),
      (SlotKind.run, SlotState.done),
    ]);
    expect(w.slotsOn(DateTime(2026, 3, 9)), hasLength(1));
    expect(w.slotsOn(DateTime(2026, 3, 11)).single.title, 'Intervals');
    expect(w.slotsOn(DateTime(2026, 3, 10)), isEmpty);
  });
}
