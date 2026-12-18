import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/sibling_signal.dart';
import 'package:run_solo/state/recording_controller.dart';
import 'package:run_solo/state/sibling_run_signals.dart';

import '../helpers.dart';

class _Rec implements SiblingSignalTransport {
  final List<Map<String, Object>> sent = [];
  @override
  Future<bool> send(Map<String, Object> extras) async {
    sent.add(extras);
    return true;
  }
}

void main() {
  late FakeRecorderGateway fake;
  late RecordingController ctl;
  late _Rec rec;
  late SiblingRunSignals signals;
  ({DateTime start, DateTime end})? stored;
  var fail = false;
  var lookups = 0;

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    fake = FakeRecorderGateway(now: now);
    ctl = RecordingController(fake, now: now);
    rec = _Rec();
    stored = (start: testNow, end: testNow.add(const Duration(minutes: 30)));
    signals = SiblingRunSignals(
      recording: ctl,
      signal: SiblingSignal(app: 'run', transport: rec, now: now),
      retryDelay: Duration.zero,
      runTimes: (id) async {
        lookups++;
        if (fail) throw StateError('read failed');
        return stored;
      },
      now: now,
    )..attach();
  });

  tearDown(() async {
    signals.detach();
    ctl.dispose();
    await fake.dispose();
  });

  test('one start when a run begins, one end when it finishes', () async {
    final r = await ctl.start(RecordMode.free, null, Units.km);
    expect(r.error, isNull);
    await settle();
    expect(rec.sent.map((e) => e['event']), ['start']);
    final id = rec.sent.single['id'] as String;
    expect(rec.sent.single['kind'], 'run');
    expect(rec.sent.single['app'], 'run');

    await ctl.stop();
    await settle();
    expect(rec.sent.map((e) => e['event']), ['start', 'end']);
    final end = rec.sent.last;
    expect(end['id'], id);
    expect(end['start_ts'], testNow.millisecondsSinceEpoch ~/ 1000);
    expect(
      end['end_ts'],
      testNow.add(const Duration(minutes: 30)).millisecondsSinceEpoch ~/ 1000,
    );
  });

  for (final broken in [true, false]) {
    test(
      'a ${broken ? 'failed' : 'empty'} lookup never infers a delete',
      () async {
        fail = broken;
        stored = null;
        await ctl.start(RecordMode.free, null, Units.km);
        await settle();
        await ctl.stop();
        await settle();
        expect(rec.sent.map((e) => e['event']), ['start']);
        expect(lookups, greaterThan(1)); // retried, then skipped
      },
    );
  }

  test('recovery: finish sends end with the saved times', () async {
    await signals.recoveredFinished('orphan-run-1');
    expect(rec.sent.single['event'], 'end');
    expect(rec.sent.single['id'], 'orphan-run-1');
    expect(rec.sent.single['start_ts'], testNow.millisecondsSinceEpoch ~/ 1000);
  });

  test('recovery: finish with an unreadable file sends nothing', () async {
    stored = null;
    await signals.recoveredFinished('orphan-run-1');
    expect(rec.sent, isEmpty);
  });

  test('recovery: discard sends delete with the journal times', () async {
    await signals.recoveredDiscarded(
      'orphan-run-1',
      testNow,
      testNow.add(const Duration(minutes: 5)),
    );
    expect(rec.sent.single['event'], 'delete');
    expect(
      rec.sent.single['end_ts'],
      testNow.millisecondsSinceEpoch ~/ 1000 + 300,
    );
  });

  test('a live discard sends exactly start then delete', () async {
    await ctl.start(RecordMode.free, null, Units.km);
    await settle();
    await ctl.discard();
    await settle();
    expect(rec.sent.map((e) => e['event']), ['start', 'delete']);
    expect(rec.sent.first['id'], rec.sent.last['id']);
    expect(
      (rec.sent.last['end_ts'] as int) > (rec.sent.last['start_ts'] as int),
      isTrue,
    );
  });

  test('a failed discard sends no delete and the run still ends', () async {
    await ctl.start(RecordMode.free, null, Units.km);
    await settle();
    fake.discardError = StateError('refused');
    await expectLater(ctl.discard(), throwsStateError);
    fake.discardError = null;
    await ctl.stop();
    await settle();
    expect(rec.sent.map((e) => e['event']), ['start', 'end']);
  });

  test(
    'an end waiting on a lookup is dropped when the run is deleted',
    () async {
      final gate = Completer<({DateTime start, DateTime end})?>();
      final local = SiblingRunSignals(
        recording: ctl,
        signal: SiblingSignal(app: 'run', transport: rec, now: now),
        runTimes: (id) => gate.future,
        retryDelay: Duration.zero,
        now: now,
      );
      signals.detach();
      local.attach();
      await ctl.start(RecordMode.free, null, Units.km);
      await settle();
      final id = rec.sent.single['id'] as String;
      await ctl.stop();
      await settle();
      await local.runDeleted(
        id,
        testNow,
        testNow.add(const Duration(minutes: 5)),
      );
      gate.complete((
        start: testNow,
        end: testNow.add(const Duration(minutes: 5)),
      ));
      await settle();
      expect(rec.sent.map((e) => e['event']), ['start', 'delete']);
      local.detach();
    },
  );

  test('edit sends the new times, delete the original ones', () async {
    final s = DateTime.fromMillisecondsSinceEpoch(1766040000 * 1000);
    await signals.runEdited(
      'run-0001-abcd',
      s.add(const Duration(seconds: 10)),
      s.add(const Duration(seconds: 3610)),
    );
    await signals.runDeleted(
      'run-0001-abcd',
      s,
      s.add(const Duration(seconds: 3600)),
    );
    expect(rec.sent[0]['event'], 'edit');
    expect(rec.sent[0]['start_ts'], 1766040010);
    expect(rec.sent[0]['end_ts'], 1766043610);
    expect(rec.sent[1]['event'], 'delete');
    expect(rec.sent[1]['start_ts'], 1766040000);
    expect(rec.sent[1]['end_ts'], 1766043600);
  });
}
