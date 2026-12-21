/// Health Supreme's post-run synthesis per run, kept apart from the run files
/// and from the strain store (`session-synthesis.json`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../platform/session_strain.dart' show SessionStrainTransport;
import '../platform/session_synthesis.dart';
import 'session_strain_store.dart' show SessionStrainPersistence, StrainRecord;

@immutable
class SynthesisRecord {
  const SynthesisRecord({
    required this.strain,
    required this.covered,
    required this.avgHr,
    required this.maxHr,
    required this.zoneS,
    required this.hrr60Bpm,
    required this.recoveryEtaH,
    required this.isFinal,
    required this.scoredAt,
  });
  final double strain;
  final double covered;
  final int? avgHr;
  final int? maxHr;
  final List<int>? zoneS;
  final int? hrr60Bpm;
  final int? recoveryEtaH;
  final bool isFinal;
  final int scoredAt;

  factory SynthesisRecord.of(SessionSynthesis s) => SynthesisRecord(
    strain: s.strain,
    covered: s.covered,
    avgHr: s.avgHr,
    maxHr: s.maxHr,
    zoneS: s.zoneS,
    hrr60Bpm: s.hrr60Bpm,
    recoveryEtaH: s.recoveryEtaH,
    isFinal: s.isFinal,
    scoredAt: s.scoredAt,
  );

  /// The strain half, in the shape the strain chips read.
  StrainRecord get asStrain => StrainRecord(
    strain: strain,
    covered: covered,
    avgHr: avgHr,
    isFinal: isFinal,
    scoredAt: scoredAt,
  );

  Map<String, Object?> toJson() => {
    'strain': strain,
    'covered': covered,
    'avgHr': avgHr,
    'maxHr': maxHr,
    'zoneS': zoneS,
    'hrr60Bpm': hrr60Bpm,
    'recoveryEtaH': recoveryEtaH,
    'final': isFinal,
    'scoredAt': scoredAt,
  };

  /// Null for anything that is not a record this app wrote: a damaged file
  /// drops the record, it never shows a half-read one.
  static SynthesisRecord? fromJson(Object? j) {
    if (j is! Map) return null;
    final strain = j['strain'];
    final covered = j['covered'];
    final scoredAt = j['scoredAt'];
    final fin = j['final'];
    if (strain is! num || covered is! num || scoredAt is! int) return null;
    if (fin is! bool || !strain.isFinite || !covered.isFinite) return null;
    int? opt(String k) => j[k] is int ? j[k] as int : null;
    for (final k in ['avgHr', 'maxHr', 'hrr60Bpm', 'recoveryEtaH']) {
      if (j[k] != null && j[k] is! int) return null;
    }
    List<int>? zones;
    final z = j['zoneS'];
    if (z != null) {
      if (z is! List || z.length != 5 || z.any((e) => e is! int)) return null;
      zones = List<int>.unmodifiable(z.cast<int>());
    }
    return SynthesisRecord(
      strain: strain.toDouble(),
      covered: covered.toDouble(),
      avgHr: opt('avgHr'),
      maxHr: opt('maxHr'),
      zoneS: zones,
      hrr60Bpm: opt('hrr60Bpm'),
      recoveryEtaH: opt('recoveryEtaH'),
      isFinal: fin,
      scoredAt: scoredAt,
    );
  }
}

/// Synthesis per run id; one record per id, at most [maxRecords] (the oldest
/// `scored_at` goes first), none older than [pruneDays]. Merge rule:
/// [synthesisReplaces].
class SessionSynthesisStore extends ChangeNotifier {
  SessionSynthesisStore(this._persistence, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final SessionStrainPersistence _persistence;
  final DateTime Function() _now;
  final Map<String, SynthesisRecord> _byId = {};

  static const int pruneDays = 120;
  static const int maxRecords = 512;

  int get length => _byId.length;
  SynthesisRecord? of(String id) => _byId[id];

  int _cutoff() =>
      _now().millisecondsSinceEpoch ~/ 1000 - pruneDays * 24 * 3600;

  Future<void>? _loaded;

  /// Loads once; [apply] and [remove] wait for it.
  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    final data = await _persistence.load();
    final runs = data?['runs'];
    final next = <String, SynthesisRecord>{};
    if (runs is Map) {
      final cutoff = _cutoff();
      runs.forEach((id, v) {
        final r = SynthesisRecord.fromJson(v);
        if (id is String && r != null && r.scoredAt >= cutoff) next[id] = r;
      });
    }
    // Bounded on load too: a file from a build with a bigger cap.
    _byId
      ..clear()
      ..addAll(_capped(next));
    notifyListeners();
  }

  Map<String, SynthesisRecord> _capped(Map<String, SynthesisRecord> m) {
    if (m.length <= maxRecords) return m;
    final newest = m.entries.toList()
      ..sort((a, b) => b.value.scoredAt.compareTo(a.value.scoredAt));
    return {for (final e in newest.take(maxRecords)) e.key: e.value};
  }

  /// True when [s] became the stored value. Throws, storing nothing, when the
  /// write fails.
  Future<bool> apply(SessionSynthesis s) => _serial(() => _apply(s));

  Future<bool> _apply(SessionSynthesis s) async {
    await load();
    if (s.scoredAt < _cutoff()) return false;
    final have = _byId[s.id];
    if (have != null &&
        !synthesisReplaces(
          storedFinal: have.isFinal,
          storedScoredAt: have.scoredAt,
          incomingFinal: s.isFinal,
          incomingScoredAt: s.scoredAt,
        )) {
      return false;
    }
    final next = _capped(
      Map<String, SynthesisRecord>.of(_byId)..[s.id] = SynthesisRecord.of(s),
    );
    // Older than everything in a full store: nothing to write or tell anyone.
    if (!next.containsKey(s.id)) return false;
    await _persist(next);
    _byId
      ..clear()
      ..addAll(next);
    notifyListeners();
    return true;
  }

  /// A deleted run drops its record.
  Future<void> remove(String id) => _serial(() => _remove(id));

  Future<void> _remove(String id) async {
    await load();
    if (!_byId.containsKey(id)) return;
    final next = Map<String, SynthesisRecord>.of(_byId)..remove(id);
    await _persist(next);
    _byId
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  Future<void> _tail = Future<void>.value();

  /// One mutation at a time, in call order, so a slow write cannot land over a
  /// newer one. A failure reaches its own caller only.
  Future<T> _serial<T>(Future<T> Function() job) {
    final done = _tail.then((_) => job());
    _tail = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<void> _persist(Map<String, SynthesisRecord> m) => _persistence.save({
    'v': 1,
    'runs': {for (final e in m.entries) e.key: e.value.toJson()},
  });
}

/// Drains native's synthesis queue into [SessionSynthesisStore]: on start, on
/// resume, and when native pokes a running app. One pass at a time; a request
/// that arrives during a pass earns one more pass.
class SessionSynthesisSync {
  SessionSynthesisSync({
    required this.store,
    required this.transport,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final SessionSynthesisStore store;
  final SessionStrainTransport transport;
  final DateTime Function() _now;

  Future<void>? _running;
  bool _again = false;

  void attach() => transport.onPoke(() => unawaited(drain()));

  Future<void> drain() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _loop();
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        try {
          await _pass();
        } catch (e) {
          debugPrint('session synthesis: drain failed ($e)');
        }
      } while (_again);
    } finally {
      _running = null;
    }
  }

  Future<void> _pass() async {
    final entries = await transport.peek();
    if (entries.isEmpty) return;
    var ackThrough = 0;
    for (final e in entries) {
      final s = _decode(e.json);
      if (s != null) {
        try {
          await store.apply(s);
        } catch (err) {
          // Not stored: leave it (and everything after it) queued to replay.
          debugPrint('session synthesis: store failed ($err)');
          break;
        }
      }
      if (e.seq > ackThrough) ackThrough = e.seq;
    }
    if (ackThrough > 0) await transport.ack(ackThrough);
  }

  SessionSynthesis? _decode(String json) {
    try {
      final j = jsonDecode(json);
      if (j is! Map) return null;
      return decodeSessionSynthesis(j.cast<String, Object?>(), now: _now());
    } catch (_) {
      return null;
    }
  }
}
