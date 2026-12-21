import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/session_strain.dart';
import 'package:run_solo/platform/session_synthesis.dart';
import 'package:run_solo/state/session_strain_store.dart';
import 'package:run_solo/state/session_synthesis_store.dart';

final DateTime t0 = DateTime.fromMillisecondsSinceEpoch(1766044400 * 1000);

SessionSynthesis synth({
  String id = 'run-0001-abcd',
  double strain = 11.4,
  bool isFinal = true,
  int scoredAt = 1766044200,
  int? avgHr = 142,
  List<int>? zoneS,
}) => SessionSynthesis(
  id: id,
  startTs: 1766040000,
  endTs: 1766043600,
  strain: strain,
  covered: 0.99,
  avgHr: avgHr,
  maxHr: null,
  zoneS: zoneS,
  hrr60Bpm: null,
  recoveryEtaH: null,
  isFinal: isFinal,
  scoredAt: scoredAt,
  sentAt: scoredAt + 1,
);

Map<String, Object?> extras({
  String id = 'run-0001-abcd',
  double strain = 11.4,
  bool isFinal = true,
  int scoredAt = 1766044200,
}) => {
  'v': 1,
  'app': 'run',
  'id': id,
  'start_ts': 1766040000,
  'end_ts': 1766043600,
  'strain': strain,
  'covered': 0.99,
  'final': isFinal,
  'scored_at': scoredAt,
  'sent_at': scoredAt + 1,
};

class FakeTransport implements SessionStrainTransport {
  List<SessionStrainEntry> queue = [];
  final List<int> acks = [];
  void Function()? poke;

  @override
  Future<List<SessionStrainEntry>> peek() async => List.of(queue);

  @override
  Future<void> ack(int seq) async {
    acks.add(seq);
    queue = queue.where((e) => e.seq > seq).toList();
  }

  @override
  void onPoke(void Function()? handler) => poke = handler;
}

SessionStrainEntry entry(int seq, Object m) =>
    SessionStrainEntry(seq, m is String ? m : jsonEncode(m));

void main() {
  late MemorySessionStrainPersistence disk;
  late SessionSynthesisStore store;

  setUp(() async {
    disk = MemorySessionStrainPersistence();
    store = SessionSynthesisStore(disk, now: () => t0);
    await store.load();
  });

  group('merge rule', () {
    test('a final record is never replaced by a non-final one', () async {
      await store.apply(synth(isFinal: true, scoredAt: 1766044200));
      expect(
        await store.apply(synth(isFinal: false, scoredAt: 1766044900)),
        isFalse,
      );
      expect(store.of('run-0001-abcd')!.isFinal, isTrue);
      expect(store.of('run-0001-abcd')!.scoredAt, 1766044200);
    });

    test('a later final replaces a final; an earlier final does not', () async {
      await store.apply(synth(strain: 10, scoredAt: 1766044200));
      expect(
        await store.apply(synth(strain: 11, scoredAt: 1766044300)),
        isTrue,
      );
      expect(store.of('run-0001-abcd')!.strain, 11);
      expect(
        await store.apply(synth(strain: 9, scoredAt: 1766044250)),
        isFalse,
      );
      expect(store.of('run-0001-abcd')!.strain, 11);
    });

    test('partial then final replaces', () async {
      await store.apply(synth(isFinal: false, scoredAt: 1766043700));
      expect(await store.apply(synth(scoredAt: 1766044200)), isTrue);
      expect(store.of('run-0001-abcd')!.isFinal, isTrue);
    });

    test('an older partial is ignored', () async {
      await store.apply(synth(isFinal: false, scoredAt: 1766043700));
      expect(
        await store.apply(synth(isFinal: false, scoredAt: 1766043600)),
        isFalse,
      );
      expect(store.of('run-0001-abcd')!.scoredAt, 1766043700);
    });

    test('equal scored_at: the later arrival wins', () async {
      await store.apply(synth(isFinal: false, strain: 9, scoredAt: 1766043700));
      await store.apply(
        synth(isFinal: false, strain: 10, scoredAt: 1766043700),
      );
      expect(store.of('run-0001-abcd')!.strain, 10);
    });

    test('one record per session id', () async {
      await store.apply(synth());
      await store.apply(synth(scoredAt: 1766044300));
      expect(store.length, 1);
    });
  });

  group('storage', () {
    test('survives a reload with every field', () async {
      await store.apply(synth(zoneS: [1, 2, 3, 4, 5]));
      final again = SessionSynthesisStore(disk, now: () => t0);
      await again.load();
      final r = again.of('run-0001-abcd')!;
      expect(r.zoneS, [1, 2, 3, 4, 5]);
      expect(r.avgHr, 142);
      expect(r.maxHr, isNull);
    });

    test('older than 120 days: not stored; load prunes the same', () async {
      final nowS = t0.millisecondsSinceEpoch ~/ 1000;
      expect(
        await store.apply(synth(scoredAt: nowS - 121 * 24 * 3600)),
        isFalse,
      );
      expect(store.length, 0);
    });

    test('the store holds at most maxRecords, the oldest go first', () async {
      final nowS = t0.millisecondsSinceEpoch ~/ 1000;
      final many = {
        for (var i = 0; i < SessionSynthesisStore.maxRecords + 3; i++)
          'run-${i.toString().padLeft(4, '0')}-abcd': synth(
            id: 'run-${i.toString().padLeft(4, '0')}-abcd',
            scoredAt: nowS - 10000 + i,
          ),
      };
      disk.data = {
        'v': 1,
        'runs': {
          for (final e in many.entries)
            e.key: SynthesisRecord.of(e.value).toJson(),
        },
      };
      final s = SessionSynthesisStore(disk, now: () => t0);
      await s.load();
      expect(s.length, SessionSynthesisStore.maxRecords);
      expect(s.of('run-0000-abcd'), isNull);
      expect(s.of('run-0002-abcd'), isNull);
      expect(s.of('run-0003-abcd'), isNotNull);
      await s.apply(synth(id: 'run-9999-abcd', scoredAt: nowS));
      expect(s.length, SessionSynthesisStore.maxRecords);
      expect(s.of('run-0003-abcd'), isNull);
      expect(s.of('run-9999-abcd'), isNotNull);
    });

    test('a record older than a full store writes and tells nobody', () async {
      final nowS = t0.millisecondsSinceEpoch ~/ 1000;
      disk.data = {
        'v': 1,
        'runs': {
          for (var i = 0; i < SessionSynthesisStore.maxRecords; i++)
            'run-${i.toString().padLeft(4, '0')}-abcd': SynthesisRecord.of(
              synth(
                id: 'run-${i.toString().padLeft(4, '0')}-abcd',
                scoredAt: nowS - 1000 + i,
              ),
            ).toJson(),
        },
      };
      final s = SessionSynthesisStore(disk, now: () => t0);
      await s.load();
      final before = disk.data;
      var told = 0;
      s.addListener(() => told++);
      final kept = await s.apply(
        synth(id: 'run-9999-abcd', scoredAt: nowS - 5000),
      );
      expect(kept, isFalse);
      expect(told, 0);
      expect(identical(disk.data, before), isTrue, reason: 'nothing written');
      expect(s.of('run-9999-abcd'), isNull);
    });

    test('a failed write throws and stores nothing', () async {
      disk.failSaves = true;
      await expectLater(store.apply(synth()), throwsA(anything));
      expect(store.of('run-0001-abcd'), isNull);
    });

    test('a damaged record is dropped, not half shown', () async {
      disk.data = {
        'v': 1,
        'runs': {
          'run-0001-abcd': {
            'strain': 11.4,
            'covered': 0.99,
            'zoneS': [1, 2, 3],
            'final': true,
            'scoredAt': 1766044200,
          },
          'run-0002-abcd': 'junk',
        },
      };
      final s = SessionSynthesisStore(disk, now: () => t0);
      await s.load();
      expect(s.length, 0);
    });

    test(
      'remove drops the run, survives a reload, and notifies once',
      () async {
        await store.apply(synth());
        var n = 0;
        store.addListener(() => n++);
        await store.remove('run-0001-abcd');
        await store.remove('run-0001-abcd');
        expect(n, 1);
        final again = SessionSynthesisStore(disk, now: () => t0);
        await again.load();
        expect(again.of('run-0001-abcd'), isNull);
      },
    );

    test('its own file does not collide with the strain file', () async {
      final dir = await Directory.systemTemp.createTemp('synth-store');
      addTearDown(() => dir.delete(recursive: true));
      final s = SessionSynthesisStore(
        FileSessionStrainPersistence(dir, fileName: 'session-synthesis.json'),
        now: () => t0,
      );
      await s.load();
      await s.apply(synth());
      expect(dir.listSync().map((f) => f.path.split('/').last).toList(), [
        'session-synthesis.json',
      ]);
    });
  });

  group('strain follows the later scored_at', () {
    late SessionStrainStore strainStore;
    setUp(() async {
      strainStore = SessionStrainStore(
        MemorySessionStrainPersistence(),
        now: () => t0,
      )..linkSynthesis(store);
      await strainStore.load();
    });

    test('synthesis alone shows its strain', () async {
      await store.apply(synth(strain: 10.5));
      expect(strainStore.of('run-0001-abcd')!.strain, 10.5);
    });

    test('the later of the two wins, either way round', () async {
      await strainStore.apply(
        SessionStrain(
          app: 'run',
          id: 'run-0001-abcd',
          startTs: 1766040000,
          endTs: 1766043600,
          strain: 9.0,
          covered: 0.99,
          avgHr: null,
          isFinal: true,
          scoredAt: 1766044100,
          sentAt: 1766044101,
        ),
      );
      await store.apply(synth(strain: 11.4, scoredAt: 1766044200));
      expect(strainStore.of('run-0001-abcd')!.strain, 11.4);
      await store.apply(synth(strain: 12.0, scoredAt: 1766044300));
      expect(strainStore.of('run-0001-abcd')!.strain, 12.0);
    });

    test('a later strain record outranks an older synthesis', () async {
      await store.apply(synth(strain: 10.0, scoredAt: 1766044200));
      await strainStore.apply(
        SessionStrain(
          app: 'run',
          id: 'run-0001-abcd',
          startTs: 1766040000,
          endTs: 1766043600,
          strain: 10.2,
          covered: 0.99,
          avgHr: null,
          isFinal: true,
          scoredAt: 1766044300,
          sentAt: 1766044301,
        ),
      );
      expect(strainStore.of('run-0001-abcd')!.strain, 10.2);
    });

    test('a synthesis change reaches strain listeners', () async {
      var n = 0;
      strainStore.addListener(() => n++);
      await store.apply(synth());
      expect(n, 1);
    });
  });

  group('drain', () {
    late FakeTransport transport;
    late SessionSynthesisSync sync;

    setUp(() {
      transport = FakeTransport();
      sync = SessionSynthesisSync(
        store: store,
        transport: transport,
        now: () => t0,
      );
    });

    test('stores what native queued and acks through the last seq', () async {
      transport.queue = [
        entry(5, extras(isFinal: false, scoredAt: 1766043700)),
        entry(6, extras()),
      ];
      await sync.drain();
      expect(store.of('run-0001-abcd')!.isFinal, isTrue);
      expect(transport.acks, [6]);
      expect(transport.queue, isEmpty);
    });

    test('duplicate delivery is a no-op', () async {
      transport.queue = [entry(5, extras()), entry(6, extras())];
      await sync.drain();
      transport.queue = [entry(7, extras())];
      await sync.drain();
      expect(store.length, 1);
      expect(transport.acks, [6, 7]);
    });

    test('a strain payload on the synthesis queue is not stored', () async {
      final strainOnly = extras()..remove('final');
      transport.queue = [entry(1, strainOnly), entry(2, 'not json')];
      await sync.drain();
      expect(store.length, 0);
      expect(transport.acks, [2], reason: 'junk is acked, not replayed');
    });

    test('a failed write leaves it queued, earlier ones acked', () async {
      transport.queue = [
        entry(1, extras()),
        entry(2, extras(id: 'run-0002-abcd')),
      ];
      // The first lands, then the disk fails.
      var saves = 0;
      final flaky = _FlakyPersistence(() => ++saves > 1);
      final s = SessionSynthesisStore(flaky, now: () => t0);
      final syn = SessionSynthesisSync(
        store: s,
        transport: transport,
        now: () => t0,
      );
      await syn.drain();
      expect(transport.acks, [1]);
      expect(transport.queue.map((e) => e.seq), [2]);
    });

    test('poke drains again', () async {
      sync.attach();
      transport.queue = [entry(1, extras())];
      transport.poke!();
      await sync.drain();
      expect(store.of('run-0001-abcd'), isNotNull);
    });
  });
}

class _FlakyPersistence implements SessionStrainPersistence {
  _FlakyPersistence(this.shouldFail);
  final bool Function() shouldFail;
  Map<String, Object?>? data;

  @override
  Future<Map<String, Object?>?> load() async => data;

  @override
  Future<void> save(Map<String, Object?> d) async {
    if (shouldFail()) throw StateError('save failed');
    data = d;
  }
}
