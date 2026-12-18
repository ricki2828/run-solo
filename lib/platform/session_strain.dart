/// Health Supreme session strain, contract v1 (`session_strain_v1.json`).
library;

import 'package:flutter/services.dart';

const int kSessionStrainVersion = 1;

/// One validated `session_strain` payload.
class SessionStrain {
  const SessionStrain({
    required this.app,
    required this.id,
    required this.startTs,
    required this.endTs,
    required this.strain,
    required this.covered,
    required this.avgHr,
    required this.isFinal,
    required this.scoredAt,
    required this.sentAt,
  });
  final String app;
  final String id;
  final int startTs;
  final int endTs;
  final double strain;
  final double covered;
  final int? avgHr;
  final bool isFinal;
  final int scoredAt;
  final int sentAt;
}

final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
const int _skewSec = 300;
const int _maxSessionSec = 24 * 3600;

/// Null when [extras] satisfy the contract, else a short reason. `app` may be
/// `run` or `gym` here; whether it is this app's is [decodeSessionStrain]'s call.
String? validateSessionStrainExtras(
  Map<String, Object?> extras, {
  required DateTime now,
}) {
  final nowS = now.millisecondsSinceEpoch ~/ 1000;
  final v = extras['v'];
  if (v is! int || v != kSessionStrainVersion) return 'version';
  final app = extras['app'];
  if (app != 'run' && app != 'gym') return 'app';
  final id = extras['id'];
  if (id is! String || !_idPattern.hasMatch(id)) return 'id';
  final start = extras['start_ts'];
  final end = extras['end_ts'];
  final scored = extras['scored_at'];
  final sent = extras['sent_at'];
  if (start is! int || end is! int || scored is! int || sent is! int) {
    return 'ts';
  }
  if (start <= 0 || scored <= 0 || sent <= 0) return 'ts';
  if (end <= start || end - start > _maxSessionSec) return 'span';
  for (final t in [start, end, scored, sent]) {
    if (t > nowS + _skewSec) return 'skew';
  }
  final strain = extras['strain'];
  if (strain is! num || !strain.isFinite || strain < 0 || strain > 21) {
    return 'strain';
  }
  final covered = extras['covered'];
  if (covered is! num || !covered.isFinite || covered < 0.8 || covered > 1.0) {
    return 'covered';
  }
  if (extras.containsKey('avg_hr') && extras['avg_hr'] != null) {
    final hr = extras['avg_hr'];
    if (hr is! int || hr < 30 || hr > 250) return 'avg_hr';
  }
  if (extras['final'] is! bool) return 'final';
  return null;
}

/// The payload as this app's own, or null: contract-valid AND for [app].
SessionStrain? decodeSessionStrain(
  Map<String, Object?> extras, {
  required DateTime now,
  String app = 'run',
}) {
  if (validateSessionStrainExtras(extras, now: now) != null) return null;
  if (extras['app'] != app) return null;
  return SessionStrain(
    app: app,
    id: extras['id']! as String,
    startTs: extras['start_ts']! as int,
    endTs: extras['end_ts']! as int,
    // -0.0 reads as 0.0: it must never show as "-0.0".
    strain: (extras['strain']! as num) == 0
        ? 0.0
        : (extras['strain']! as num).toDouble(),
    covered: (extras['covered']! as num).toDouble(),
    avgHr: extras['avg_hr'] as int?,
    isFinal: extras['final']! as bool,
    scoredAt: extras['scored_at']! as int,
    sentAt: extras['sent_at']! as int,
  );
}

/// One queued record from native: its sequence number and the JSON text.
class SessionStrainEntry {
  const SessionStrainEntry(this.seq, this.json);
  final int seq;
  final String json;
}

abstract class SessionStrainTransport {
  Future<List<SessionStrainEntry>> peek();
  Future<void> ack(int seq);
  void onPoke(void Function()? handler);
}

/// Native's queue behind a MethodChannel. `poke` arrives while the app runs.
class ChannelSessionStrainTransport implements SessionStrainTransport {
  ChannelSessionStrainTransport();
  static const MethodChannel channel = MethodChannel(
    'app.runsupreme/session_strain',
  );

  @override
  Future<List<SessionStrainEntry>> peek() async {
    try {
      final raw = await channel.invokeMethod<List<Object?>>('peek');
      return [
        for (final e in raw ?? const <Object?>[])
          if (e is Map && e['seq'] is int && e['json'] is String)
            SessionStrainEntry(e['seq'] as int, e['json'] as String),
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<void> ack(int seq) async {
    try {
      await channel.invokeMethod<void>('ack', {'seq': seq});
    } on MissingPluginException {
      // No native side (tests, iOS): nothing queued, nothing to ack.
    }
  }

  @override
  void onPoke(void Function()? handler) {
    channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method == 'poke') handler();
              return null;
            },
    );
  }
}
