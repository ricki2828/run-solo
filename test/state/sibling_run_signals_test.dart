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
  late bool installed;
  late SiblingRunSignals signals;
  ({DateTime start, DateTime end})? stored;

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    fake = FakeRecorderGateway(now: now);
    ctl = RecordingController(fake, now: now);
    rec = _Rec();
    installed = true;
    stored = (start: testNow, end: testNow.add(const Duration(minutes: 30)));
    signals = SiblingRunSignals(
      recording: ctl,
      signal: SiblingSignal(
        app: 'run',
        transport: rec,
        installed: () async => installed,
        now: now,
      ),
      runTimes: (id) async => stored,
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

  test('no file kept: the open session is closed with delete', () async {
    stored = null;
    await ctl.start(RecordMode.free, null, Units.km);
    await settle();
    await ctl.stop();
    await settle();
    expect(rec.sent.map((e) => e['event']), ['start', 'delete']);
  });

  test('nothing is sent when Health Supreme is missing', () async {
    installed = false;
    await ctl.start(RecordMode.free, null, Units.km);
    await settle();
    await ctl.stop();
    await settle();
    expect(rec.sent, isEmpty);
  });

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
