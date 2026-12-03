import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

/// B1: the server's v2 reply (Health Age FORMULA_V 2, measured factors, fixed
/// slots) must still parse in this package. The server test suite pins the same
/// file to what the server really sends.
void main() {
  test('a v2 server reply parses', () {
    final file = File('companion-server/tests/fixtures/overlay_v2_reply.json');
    final s = OverlaySnapshot.parse(jsonDecode(file.readAsStringSync()))!;
    expect(s.formulaV, 2);
    expect(s.healthAge!.value, isNotNull);
    final factors = {for (final f in s.healthAge!.factors) f.key: f};
    expect(factors['rhr']!.status, FactorStatus.ok);
    // An additive key this package does not know (vo2_as_of) must not break it.
    expect(file.readAsStringSync(), contains('"vo2_as_of"'));
    expect(factors['vo2']!.status, FactorStatus.ok);
    expect(factors['strength']!.status, FactorStatus.missing);
    expect(factors.containsKey('sleep'), isFalse);
    final fixed = s.week!.slots.where((x) => x.kind == SlotKind.fixed);
    expect(fixed.map((x) => x.state), [SlotState.done, SlotState.planned]);
    expect(s.valueOf('2026-11-23', HabitRow.food), 'yes');
  });
}
