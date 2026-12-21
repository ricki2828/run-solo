/// Health Supreme's strain per run, kept apart from the run files.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/session_strain.dart';
import 'session_synthesis_store.dart' show SessionSynthesisStore;

@immutable
class StrainRecord {
  const StrainRecord({
    required this.strain,
    required this.covered,
    required this.avgHr,
    required this.isFinal,
    required this.scoredAt,
  });
  final double strain;
  final double covered;
  final int? avgHr;
  final bool isFinal;
  final int scoredAt;

  Map<String, Object?> toJson() => {
    'strain': strain,
    'covered': covered,
    'avgHr': avgHr,
    'final': isFinal,
    'scoredAt': scoredAt,
  };

  static StrainRecord? fromJson(Object? j) {
    if (j is! Map) return null;
    final strain = j['strain'];
    final covered = j['covered'];
    final scoredAt = j['scoredAt'];
    final hr = j['avgHr'];
    final fin = j['final'];
    if (strain is! num || covered is! num || scoredAt is! int) return null;
    if (fin is! bool || (hr != null && hr is! int)) return null;
    if (!strain.isFinite || !covered.isFinite) return null;
    return StrainRecord(
      strain: strain.toDouble(),
      covered: covered.toDouble(),
      avgHr: hr as int?,
      isFinal: fin,
      scoredAt: scoredAt,
    );
  }
}

abstract class SessionStrainPersistence {
  Future<Map<String, Object?>?> load();

  /// Throws when the write failed, so the caller can keep the record queued.
  Future<void> save(Map<String, Object?> data);
}

class MemorySessionStrainPersistence implements SessionStrainPersistence {
  Map<String, Object?>? data;
  bool failSaves = false;

  @override
  Future<Map<String, Object?>?> load() async => data;

  @override
  Future<void> save(Map<String, Object?> d) async {
    if (failSaves) throw StateError('save failed');
    data = d;
  }
}

/// `<dir>/session-strain.json`, tmp then rename. Not part of any run file.
class FileSessionStrainPersistence implements SessionStrainPersistence {
  FileSessionStrainPersistence(
    this.dir, {
    this.fileName = 'session-strain.json',
  });
  final Directory dir;
  final String fileName;
  File get _file => File('${dir.path}/$fileName');
  static int _tmpSeq = 0;

  @override
  Future<Map<String, Object?>?> load() async {
    try {
      if (!await _file.exists()) return null;
      final j = jsonDecode(await _file.readAsString());
      return j is Map ? j.cast<String, Object?>() : null;
    } catch (e) {
      debugPrint('$fileName: unreadable ($e)');
      return null;
    }
  }

  @override
  Future<void> save(Map<String, Object?> data) async {
    await dir.create(recursive: true);
    // A name of its own per save: concurrent saves never share a temp file.
    final tmp = File('${_file.path}.${_tmpSeq++}.$pid.tmp');
    try {
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename(_file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }
}

/// Strain per run id, last write wins by `scored_at` (equal: later arrival).
/// Kept in its own file so run files and their schema are untouched.
class SessionStrainStore extends ChangeNotifier {
  SessionStrainStore(this._persistence, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final SessionStrainPersistence _persistence;
  final DateTime Function() _now;
  final Map<String, StrainRecord> _byId = {};

  static const int pruneDays = 120;

  int get length => _byId.length;

  SessionSynthesisStore? _synthesis;

  /// Links the synthesis store: [of] then answers with whichever of the two
  /// scored the run later (the contract's `agreesWithStrain`), and a change
  /// there notifies this store's listeners too.
  void linkSynthesis(SessionSynthesisStore store) {
    _synthesis?.removeListener(notifyListeners);
    _synthesis = store..addListener(notifyListeners);
  }

  @override
  void dispose() {
    _synthesis?.removeListener(notifyListeners);
    super.dispose();
  }

  /// The strain to show for [id]: of the strain record and the synthesis's strain,
  /// a final one is never replaced by a non-final one; otherwise the later
  /// `scored_at`, and on a tie the synthesis (the richer record).
  StrainRecord? of(String id) {
    final own = _byId[id];
    final other = _synthesis?.of(id)?.asStrain;
    if (other == null) return own;
    if (own == null) return other;
    // A final record is never replaced by a non-final one (the contract's merge rule, across both feeds).
    if (other.isFinal != own.isFinal) return other.isFinal ? other : own;
    return other.scoredAt >= own.scoredAt ? other : own;
  }

  int _cutoff() =>
      _now().millisecondsSinceEpoch ~/ 1000 - pruneDays * 24 * 3600;

  Future<void>? _loaded;

  /// Loads once; [apply] and [remove] wait for it, so an early push cannot
  /// overwrite what is on disk with an empty map.
  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    final data = await _persistence.load();
    final runs = data?['runs'];
    _byId.clear();
    if (runs is Map) {
      final cutoff = _cutoff();
      runs.forEach((id, v) {
        final r = StrainRecord.fromJson(v);
        if (id is String && r != null && r.scoredAt >= cutoff) _byId[id] = r;
      });
    }
    notifyListeners();
  }

  /// True when [s] became the stored value. Throws, storing nothing, when the
  /// write fails.
  Future<bool> apply(SessionStrain s) => _serial(() => _apply(s));

  Future<bool> _apply(SessionStrain s) async {
    await load();
    // Older than the prune cutoff: it would be dropped at the next load anyway.
    if (s.scoredAt < _cutoff()) return false;
    final have = _byId[s.id];
    if (have != null && s.scoredAt < have.scoredAt) return false;
    final next = Map<String, StrainRecord>.of(_byId)
      ..[s.id] = StrainRecord(
        strain: s.strain,
        covered: s.covered,
        avgHr: s.avgHr,
        isFinal: s.isFinal,
        scoredAt: s.scoredAt,
      );
    await _persist(next);
    _byId
      ..clear()
      ..addAll(next);
    notifyListeners();
    return true;
  }

  /// A deleted run drops its value.
  Future<void> remove(String id) => _serial(() => _remove(id));

  Future<void> _remove(String id) async {
    await load();
    if (!_byId.containsKey(id)) return;
    final next = Map<String, StrainRecord>.of(_byId)..remove(id);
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

  Future<void> _persist(Map<String, StrainRecord> m) => _persistence.save({
    'v': 1,
    'runs': {for (final e in m.entries) e.key: e.value.toJson()},
  });
}

/// Drains native's queue into [SessionStrainStore]: on start, on resume, and
/// when native pokes a running app. One pass at a time; a request that arrives
/// during a pass earns one more pass.
class SessionStrainSync {
  SessionStrainSync({
    required this.store,
    required this.transport,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final SessionStrainStore store;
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
          debugPrint('session strain: drain failed ($e)');
        }
      } while (_again);
    } finally {
      // Same turn as the last check of _again: no call can slip between them.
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
          debugPrint('session strain: store failed ($err)');
          break;
        }
      }
      if (e.seq > ackThrough) ackThrough = e.seq;
    }
    if (ackThrough > 0) await transport.ack(ackThrough);
  }

  SessionStrain? _decode(String json) {
    try {
      final j = jsonDecode(json);
      if (j is! Map) return null;
      return decodeSessionStrain(j.cast<String, Object?>(), now: _now());
    } catch (_) {
      return null;
    }
  }
}
