import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/session_strain.dart';
import 'package:run_solo/state/session_strain_store.dart';

final DateTime t0 = DateTime.fromMillisecondsSinceEpoch(1766044100 * 1000);

SessionStrain strain({
  String id = 'run-0001-abcd',
  double s = 11.4,
  double covered = 0.99,
  bool isFinal = true,
  int scoredAt = 1766044000,
  int? avgHr = 142,
}) => SessionStrain(
  app: 'run',
  id: id,
  startTs: 1766040000,
  endTs: 1766043600,
  strain: s,
  covered: covered,
  avgHr: avgHr,
  isFinal: isFinal,
  scoredAt: scoredAt,
  sentAt: scoredAt + 1,
);

Map<String, Object?> extras({
  String id = 'run-0001-abcd',
  double s = 11.4,
  int scoredAt = 1766044000,
  String app = 'run',
}) => {
  'v': 1,
  'app': app,
  'id': id,
  'start_ts': 1766040000,
  'end_ts': 1766043600,
  'strain': s,
  'covered': 0.99,
  'avg_hr': 142,
  'final': true,
  'scored_at': scoredAt,
  'sent_at': scoredAt + 1,
};

class FakeTransport implements SessionStrainTransport {
  List<SessionStrainEntry> queue = [];
  final List<int> acks = [];
  int peeks = 0;
  bool failPeek = false;
  void Function()? poke;

  @override
  Future<List<SessionStrainEntry>> peek() async {
    peeks++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (failPeek) throw StateError('peek failed');
    return List.of(queue);
  }

  @override
  Future<void> ack(int seq) async {
    acks.add(seq);
    queue = queue.where((e) => e.seq > seq).toList();
  }

  @override
  void onPoke(void Function()? handler) => poke = handler;
}

SessionStrainEntry entry(int seq, Map<String, Object?> m) =>
    SessionStrainEntry(seq, jsonEncode(m));

/// Memory persistence whose saves take as long as [delays] says, in call order.
class SlowPersistence implements SessionStrainPersistence {
  SlowPersistence(this.delays);
  final List<Duration> delays;
  Map<String, Object?>? data;
  int calls = 0;

  @override
  Future<Map<String, Object?>?> load() async => data;

  @override
  Future<void> save(Map<String, Object?> d) async {
    final wait = calls < delays.length ? delays[calls] : Duration.zero;
    calls++;
    await Future<void>.delayed(wait);
    data = d;
  }
}

void main() {
  late MemorySessionStrainPersistence disk;
  late SessionStrainStore store;

  setUp(() async {
    disk = MemorySessionStrainPersistence();
    store = SessionStrainStore(disk, now: () => t0);
    await store.load();
  });

  group('store', () {
    test('keeps a value by run id', () async {
      await store.apply(strain());
      final r = store.of('run-0001-abcd')!;
      expect(r.strain, 11.4);
      expect(r.covered, 0.99);
      expect(r.avgHr, 142);
      expect(r.isFinal, isTrue);
      expect(store.of('other-run-id'), isNull);
    });

    test('a later scored_at replaces; an older one is ignored', () async {
      await store.apply(strain(s: 9.0, scoredAt: 1766044000, isFinal: false));
      expect(await store.apply(strain(s: 11.4, scoredAt: 1766044500)), isTrue);
      expect(store.of('run-0001-abcd')!.strain, 11.4);
      expect(await store.apply(strain(s: 5.0, scoredAt: 1766044100)), isFalse);
      expect(store.of('run-0001-abcd')!.strain, 11.4);
    });

    test(
      'equal scored_at: the later arrival wins, final does not outrank',
      () async {
        await store.apply(strain(s: 11.4, isFinal: true));
        await store.apply(strain(s: 9.0, isFinal: false));
        final r = store.of('run-0001-abcd')!;
        expect(r.strain, 9.0);
        expect(r.isFinal, isFalse);
      },
    );

    test('older than the prune cutoff: not stored, reports false', () async {
      final nowS = t0.millisecondsSinceEpoch ~/ 1000;
      final old = strain(scoredAt: nowS - 121 * 24 * 3600);
      expect(await store.apply(old), isFalse);
      expect(store.of('run-0001-abcd'), isNull);
    });

    test('remove drops the run and survives a reload', () async {
      await store.apply(strain());
      await store.remove('run-0001-abcd');
      expect(store.of('run-0001-abcd'), isNull);
      final again = SessionStrainStore(disk, now: () => t0);
      await again.load();
      expect(again.of('run-0001-abcd'), isNull);
    });

    test('listeners hear a change, and only a change', () async {
      var n = 0;
      store.addListener(() => n++);
      await store.apply(strain());
      expect(n, 1);
      await store.apply(strain(scoredAt: 1766000000)); // older: ignored
      expect(n, 1);
      await store.remove('run-0001-abcd');
      expect(n, 2);
      await store.remove('run-0001-abcd'); // already gone
      expect(n, 2);
    });

    test('a reload brings the values back', () async {
      await store.apply(strain());
      final again = SessionStrainStore(disk, now: () => t0);
      await again.load();
      expect(again.of('run-0001-abcd')!.strain, 11.4);
      expect(again.of('run-0001-abcd')!.avgHr, 142);
    });

    test(
      'load prunes values scored over 120 days ago, keeps the rest',
      () async {
        final day = 24 * 3600;
        final nowS = t0.millisecondsSinceEpoch ~/ 1000;
        await store.apply(
          strain(id: 'old-run-0001', scoredAt: nowS - 121 * day),
        );
        await store.apply(
          strain(id: 'new-run-0001', scoredAt: nowS - 119 * day),
        );
        final again = SessionStrainStore(disk, now: () => t0);
        await again.load();
        expect(again.of('old-run-0001'), isNull);
        expect(again.of('new-run-0001'), isNotNull);
      },
    );

    test('a failed write throws and leaves the value out', () async {
      disk.failSaves = true;
      await expectLater(store.apply(strain()), throwsA(anything));
      expect(store.of('run-0001-abcd'), isNull);
    });

    test('unreadable stored data loads as empty', () async {
      disk.data = {'runs': 'not a map'};
      final again = SessionStrainStore(disk, now: () => t0);
      await again.load();
      expect(again.length, 0);
    });
  });

  group('concurrent writes', () {
    test('a slow apply and a fast remove: no resurrection, no loss', () async {
      final slow = SlowPersistence([
        Duration.zero, // seeding A
        const Duration(milliseconds: 60), // apply(B): slow
        const Duration(milliseconds: 1), // remove(A): fast
      ]);
      final s = SessionStrainStore(slow, now: () => t0);
      await s.load();
      await s.apply(strain(id: 'run-0001-abcd'));
      final applying = s.apply(strain(id: 'run-0002-abcd'));
      final removing = s.remove('run-0001-abcd');
      await Future.wait([applying, removing]);
      expect(s.of('run-0001-abcd'), isNull, reason: 'a delete stays deleted');
      expect(s.of('run-0002-abcd'), isNotNull, reason: 'an acked value stays');
      final onDisk = (slow.data!['runs'] as Map).keys.toSet();
      expect(onDisk, {'run-0002-abcd'});
    });

    test(
      'two file saves at once: both finish, one valid file, no tmp left',
      () async {
        final dir = await Directory.systemTemp.createTemp('strain-race');
        addTearDown(() => dir.delete(recursive: true));
        final p = FileSessionStrainPersistence(dir);
        await Future.wait([
          for (var i = 0; i < 8; i++)
            p.save({
              'v': 1,
              'runs': {'run-$i-abcdefgh': <String, Object?>{}},
            }),
        ]);
        final names = dir
            .listSync()
            .map((f) => f.path.split('/').last)
            .toList();
        expect(names, ['session-strain.json']);
        expect(
          jsonDecode(
            File('${dir.path}/session-strain.json').readAsStringSync(),
          ),
          isA<Map>(),
        );
      },
    );
  });

  group('file persistence', () {
    test('round-trips through a file, leaves no tmp, ignores junk', () async {
      final dir = await Directory.systemTemp.createTemp('strain-store');
      addTearDown(() => dir.delete(recursive: true));
      final p = FileSessionStrainPersistence(dir);
      final s = SessionStrainStore(p, now: () => t0);
      await s.load();
      await s.apply(strain());
      expect(dir.listSync().map((f) => f.path.split('/').last).toList(), [
        'session-strain.json',
      ]);
      final again = SessionStrainStore(
        FileSessionStrainPersistence(dir),
        now: () => t0,
      );
      await again.load();
      expect(again.of('run-0001-abcd')!.strain, 11.4);
      File('${dir.path}/session-strain.json').writeAsStringSync('{not json');
      final junk = SessionStrainStore(
        FileSessionStrainPersistence(dir),
        now: () => t0,
      );
      await junk.load();
      expect(junk.length, 0);
    });
  });

  group('drain', () {
    late FakeTransport transport;
    late SessionStrainSync sync;

    setUp(() {
      transport = FakeTransport();
      sync = SessionStrainSync(
        store: store,
        transport: transport,
        now: () => t0,
      );
    });

    test('stores what native queued and acks through the last seq', () async {
      transport.queue = [
        entry(5, extras()),
        entry(6, extras(id: 'run-0002-abcd')),
      ];
      await sync.drain();
      expect(store.of('run-0001-abcd'), isNotNull);
      expect(store.of('run-0002-abcd'), isNotNull);
      expect(transport.acks, [6]);
    });

    test('an entry that fails validation is skipped and still acked', () async {
      transport.queue = [
        entry(1, extras(s: 99)),
        SessionStrainEntry(2, 'not json'),
        entry(3, extras(app: 'gym', id: 'gym-0001-abcd')),
        entry(4, extras(id: 'run-0009-abcd')),
      ];
      await sync.drain();
      expect(store.of('run-0001-abcd'), isNull);
      expect(store.of('gym-0001-abcd'), isNull);
      expect(store.of('run-0009-abcd'), isNotNull);
      expect(transport.acks, [4]);
    });

    test('a failed write is not acked, so it replays', () async {
      transport.queue = [entry(1, extras())];
      disk.failSaves = true;
      await sync.drain();
      expect(transport.acks, isEmpty);
      expect(transport.queue, hasLength(1));
      disk.failSaves = false;
      await sync.drain();
      expect(transport.acks, [1]);
      expect(store.of('run-0001-abcd'), isNotNull);
    });

    test('a failed peek does nothing and does not throw', () async {
      transport.failPeek = true;
      await sync.drain();
      expect(transport.acks, isEmpty);
    });

    test(
      'overlapping drains run one pass, then one more for the news',
      () async {
        transport.queue = [entry(1, extras())];
        final a = sync.drain();
        final b = sync.drain();
        final c = sync.drain();
        await Future.wait([a, b, c]);
        expect(transport.peeks, lessThanOrEqualTo(2));
        expect(transport.acks, [1]);
      },
    );

    test('a poke from native drains', () async {
      sync.attach();
      transport.queue = [entry(1, extras())];
      transport.poke!();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(store.of('run-0001-abcd'), isNotNull);
    });
  });
}
