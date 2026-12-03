import '../model/run_file.dart';
import '../model/sidecar.dart';
import '../run_mode.dart';
import 'analysis.dart';
import 'cooper_result.dart';

/// Which past Free runs may be a 12-minute test the runner never recorded as
/// one. The app asks; nothing is tagged without a Yes.
abstract final class CooperRetag {
  static const int minMs = 12 * 60 * 1000;
  static const int maxMs = 13 * 60 * 1000 + 30 * 1000;

  static bool lengthFits(int elapsedMs) =>
      elapsedMs >= minMs && elapsedMs <= maxMs;

  /// The test this run would be (window from the start of the recording), or
  /// null when it cannot be one: not recorded as Free, already re-tagged, on
  /// a belt, weak GPS, wrong length, or paused inside the 12 minutes. Effort
  /// is not judged here: the runner confirms it.
  static CooperResult? candidate(
    RunFile run,
    RunAnalysis a,
    RunSidecar? sidecar,
  ) {
    if (run.mode != RunMode.free ||
        sidecar?.runTypeOverride != null ||
        run.onTreadmill ||
        a.indoor ||
        a.noisy ||
        !lengthFits(run.elapsedMs)) {
      return null;
    }
    final test = CooperResult.of(
      run,
      indoor: false,
      noisy: false,
      weather: a.weather,
    );
    return test.invalid == null ? test : null;
  }
}
