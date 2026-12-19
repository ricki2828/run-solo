import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

/// A finished run tagged as the event after the fact (sidecar `parkrun`).
void main() {
  test('the tag is a sidecar input and round-trips', () {
    final s = RunSidecar(runId: 'r').withParkrun(
      const ParkrunInfo(eventTagged: true, officialTimeSeconds: 1400),
    );
    expect(s.parkrun!.eventTagged, isTrue);
    final back = RunSidecarCodec.decode(RunSidecarCodec.encode(s));
    expect(back.parkrun!.eventTagged, isTrue);
    expect(back.parkrun!.officialTimeSeconds, 1400);
    expect(s.parkrun!.toJson(), {
      'official_time_s': 1400,
      'event_tagged': true,
    });
  });

  test('a tag alone is not empty; untagged with nothing is', () {
    expect(const ParkrunInfo(eventTagged: true).isEmpty, isFalse);
    expect(const ParkrunInfo().isEmpty, isTrue);
    expect(
      RunSidecar(runId: 'r').withParkrun(const ParkrunInfo()).parkrun,
      isNull,
    );
  });

  test('an older sidecar without the flag reads as untagged', () {
    final p = ParkrunInfo.fromJson({'official_time_s': 1400});
    expect(p!.eventTagged, isFalse);
  });

  test('a bad flag is refused', () {
    expect(
      () => ParkrunInfo.fromJson({'event_tagged': 'yes'}),
      throwsA(isA<RunFileFormatException>()),
    );
  });

  test('a tagged 4.95 km clean run feeds the MID lane at its elapsed time', () {
    LiveCandidate cand({required bool tag}) => LiveCandidate(
      BoardInput(
        runId: 't',
        date: DateTime(2026, 12, 19),
        mode: RunMode.free,
        eventTagged: tag,
        runDistanceM: 4950,
        runElapsedMs: 1500000,
      ),
      const RunDerived(bestEfforts: RunBestEfforts.none),
    );
    final now = DateTime(2026, 12, 20, 9);
    final on = IdentityScores.of(
      [cand(tag: true)],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.mid];
    expect(on, isNotNull);
    expect(on!.source, '5K');
    final off = IdentityScores.of(
      [cand(tag: false)],
      now: now,
      hr: const EffortHr(190),
    )[IdentityLane.mid];
    expect(off, isNull);
  });
}
