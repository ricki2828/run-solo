/// Health Supreme's strain per run, kept apart from the run files.
library;

import 'package:flutter/foundation.dart';

import '../platform/session_strain.dart';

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

class SessionStrainStore extends ChangeNotifier {
  SessionStrainStore(this._persistence, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final SessionStrainPersistence _persistence;
  final DateTime Function() _now;

  Future<void> load() async {}
  StrainRecord? of(String id) => null;
  int get length => 0;
  Future<bool> apply(SessionStrain s) async => false;
  Future<void> remove(String id) async {}
}

/// Drains native's queue into [SessionStrainStore].
class SessionStrainSync {
  SessionStrainSync({
    required this.store,
    required this.transport,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final SessionStrainStore store;
  final SessionStrainTransport transport;
  final DateTime Function() _now;

  void attach() {}
  Future<void> drain() async {}
}
