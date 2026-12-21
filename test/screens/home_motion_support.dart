import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_engine/testing.dart' as synth;
import 'package:run_solo/app/services.dart';

import '../helpers.dart';
import '../route_fixtures.dart';
import '../run_fixtures.dart';
import 'home_hero_support.dart';

/// Synthetic runs for the last run card (public repo: nothing real).

/// When the card's runs finished: the morning of [testNow].
final DateTime motionDay = testNow.toUtc().subtract(const Duration(hours: 3));

/// A 5 km loop with a strap: easy out, a hard middle, easy home, so the
/// route reads in three zones (age max of a 1982 runner).
engine.RunFile zonedLoop({int n = 900, DateTime? start}) => onLoop(
  generator
      .generate(
        synth.SyntheticSpec(
          name: 'home_motion_loop_$n',
          id: runId(n),
          mode: engine.RunMode.free,
          lapStyle: synth.LapStyle.none,
          hr: true,
          start: start ?? motionDay,
          segments: [
            synth.Segment.cooldown(600, speedFor(375)),
            synth.Segment.free(420, speedFor(340)),
            synth.Segment.work(480, speedFor(300)),
            synth.Segment.cooldown(300, speedFor(380)),
          ],
        ),
      )
      .run,
);

/// A treadmill run with no distance (no foot pod): the time leads and there
/// is no picture, only the zone strip.
engine.RunFile beltNoDistance({int n = 901}) => generator
    .generate(
      synth.SyntheticSpec(
        name: 'home_motion_belt_$n',
        id: runId(n),
        mode: engine.RunMode.treadmill,
        lapStyle: synth.LapStyle.none,
        hr: true,
        indoor: true,
        start: motionDay,
        segments: [synth.Segment.free(1800, speedFor(360))],
      ),
    )
    .run;

/// A run with distance but no position (a foot pod indoors): splits, no map.
engine.RunFile noMapSplits({int n = 902}) {
  final run = generator
      .generate(
        synth.SyntheticSpec(
          name: 'home_motion_pod_$n',
          id: runId(n),
          mode: engine.RunMode.treadmill,
          lapStyle: synth.LapStyle.none,
          hr: true,
          start: motionDay,
          segments: [
            synth.Segment.free(700, speedFor(350)),
            synth.Segment.work(700, speedFor(320)),
            synth.Segment.cooldown(500, speedFor(370)),
          ],
        ),
      )
      .run;
  return run.copyWith(
    samples: [
      for (final s in run.samples) s.copyWith(lat: null, lon: null, accM: null),
    ],
  );
}

/// Nine of the loops above, three days apart, then a quicker tenth this
/// morning: a 5K best, and the runner's tenth run.
List<engine.RunFile> tenthRunWithBest() => [
  for (var i = 0; i < 9; i++)
    zonedLoop(
      n: 910 + i,
      start: motionDay.subtract(Duration(days: 30 - i * 3)),
    ),
  onLoop(
    generator
        .generate(
          synth.SyntheticSpec(
            name: 'home_motion_best',
            id: runId(920),
            mode: engine.RunMode.free,
            lapStyle: synth.LapStyle.none,
            hr: true,
            start: motionDay,
            segments: [synth.Segment.free(1700, speedFor(290))],
          ),
        )
        .run,
  ),
];

/// Home with [files] as the history, the lanes and race pages filled, and
/// the motion on unless [reducedMotion].
AppServices motionServices(
  List<engine.RunFile> files, {
  bool reducedMotion = false,
}) => heroServices(
  files: files,
  intervalSummary: false,
  reducedMotion: reducedMotion,
);
