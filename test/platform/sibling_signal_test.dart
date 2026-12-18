import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/sibling_signal.dart';

class _Rec implements SiblingSignalTransport {
  _Rec({this.throws = false});
  final bool throws;
  final List<Map<String, Object>> sent = [];
  @override
  Future<bool> send(Map<String, Object> extras) async {
    if (throws) throw StateError('boom');
    sent.add(extras);
    return true;
  }
}

DateTime _t(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/sibling_signal_v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  group('contract fixture', () {
    for (final c in cases) {
      final extras = (c['extras'] as Map).cast<String, Object>();
      if (c['valid'] == true) {
        test('${c['name']}: encoder produces exactly the extras', () {
          final got = encodeSiblingSignal(
            app: extras['app'] as String,
            id: extras['id'] as String,
            event: SiblingEvent.values.byName(extras['event'] as String),
            start: _t(extras['start_ts'] as int),
            end: extras['end_ts'] == null ? null : _t(extras['end_ts'] as int),
            sentAt: _t(extras['sent_at'] as int),
          );
          expect(got, extras);
          expect(validateSiblingExtras(extras), isNull);
        });
      } else {
        test('${c['name']}: rejected', () {
          expect(validateSiblingExtras(extras), isNotNull);
        });
      }
    }

    test('equal or sub-second end is clamped to start + 1', () {
      final e = encodeSiblingSignal(
        app: 'run',
        id: 'run-0001-abcd',
        event: SiblingEvent.end,
        start: DateTime.fromMillisecondsSinceEpoch(100000),
        end: DateTime.fromMillisecondsSinceEpoch(100400),
        sentAt: _t(101),
      );
      expect(e!['start_ts'], 100);
      expect(e['end_ts'], 101);
      expect(validateSiblingExtras(e), isNull);
      expect(validateSiblingExtras({...e, 'end_ts': 100}), isNotNull);
    });

    test('encoder refuses an end without end_ts and an end before start', () {
      expect(
        encodeSiblingSignal(
          app: 'run',
          id: 'run-0001-abcd',
          event: SiblingEvent.end,
          start: _t(100),
          sentAt: _t(101),
        ),
        isNull,
      );
      expect(
        encodeSiblingSignal(
          app: 'run',
          id: 'run-0001-abcd',
          event: SiblingEvent.end,
          start: _t(200),
          end: _t(100),
          sentAt: _t(201),
        ),
        isNull,
      );
      expect(
        encodeSiblingSignal(
          app: 'run',
          id: 'short',
          event: SiblingEvent.start,
          start: _t(100),
          sentAt: _t(101),
        ),
        isNull,
      );
    });
  });

  group('SiblingSignal', () {
    test('emits start, end, edit, delete with the times given', () async {
      final rec = _Rec();
      final s = SiblingSignal(
        app: 'run',
        transport: rec,
        installed: () async => true,
        now: () => _t(500),
      );
      await s.start('run-0001-abcd', _t(100));
      await s.end('run-0001-abcd', _t(100), _t(200));
      await s.edit('run-0001-abcd', _t(110), _t(210));
      await s.delete('run-0001-abcd', _t(100), _t(200));
      expect(rec.sent.map((e) => e['event']), [
        'start',
        'end',
        'edit',
        'delete',
      ]);
      expect(rec.sent[2]['start_ts'], 110);
      expect(rec.sent[2]['end_ts'], 210);
      expect(rec.sent[3]['start_ts'], 100);
      expect(rec.sent[3]['end_ts'], 200);
      expect(rec.sent.every((e) => e['sent_at'] == 500), isTrue);
    });

    test('no emit when Health Supreme is not installed', () async {
      final rec = _Rec();
      final s = SiblingSignal(
        app: 'run',
        transport: rec,
        installed: () async => false,
      );
      await s.start('run-0001-abcd', _t(100));
      expect(rec.sent, isEmpty);
    });

    test('a failing transport or installed check never throws', () async {
      final s1 = SiblingSignal(
        app: 'run',
        transport: _Rec(throws: true),
        installed: () async => true,
      );
      await s1.end('run-0001-abcd', _t(100), _t(200));
      final s2 = SiblingSignal(
        app: 'run',
        transport: _Rec(),
        installed: () async => throw StateError('no'),
      );
      await s2.end('run-0001-abcd', _t(100), _t(200));
    });
  });
}
