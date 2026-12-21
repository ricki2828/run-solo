import 'dart:async';

import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/widgets/odometer_distance.dart';
import 'package:run_solo/widgets/rolling_number.dart';
import 'package:supreme_visuals/supreme_visuals.dart' show kMotionKitPlays;

/// Runs before every test file. Phase 4 derived data (LB2) is built by a
/// background batch that `list()` never waits for; in tests it would still
/// be writing index.json when tearDown deletes the temp directory ("Directory
/// not empty"). So stores in tests build nothing by default; the index
/// tests opt in with `FileRunStore.deriveInIsolate` and await `derivedIdle`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  FileRunStore.defaultDeriveBatch = (_) async => const {};
  // The app shows odometer distance (default on); screen tests that read the
  // distance as text and the older goldens keep plain digits. The run-page
  // goldens turn it on explicitly.
  kOdometerDistance = false;
  // Rolling statement digits: plain text in every test but their own.
  kRollingNumbers = false;
  // The motion kit (odometer, pager dots, pack bars) shows final states in
  // tests, so goldens and text finders see the real figures; the kit's own
  // tests and test/golden/motion_kit_golden_test.dart turn it on.
  kMotionKitPlays = false;
  await testMain();
}
