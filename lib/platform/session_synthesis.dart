/// Health Supreme's post-run synthesis of a run, contract v1
/// (`session_synthesis_v1.json`). Extends `session_strain_v1`: same provider,
/// same caller check, its own queue and store.
///
/// Receive-only and display-only. Nothing here is computed from the run, and
/// nothing is sent back.
library;

import 'package:flutter/services.dart';

import 'session_strain.dart' show SessionStrainEntry, SessionStrainTransport;

const int kSessionSynthesisVersion = 1;

/// One validated `session_synthesis` payload.
class SessionSynthesis {
  const SessionSynthesis({
    required this.id,
    required this.startTs,
    required this.endTs,
    required this.strain,
    required this.covered,
    required this.avgHr,
    required this.maxHr,
    required this.zoneS,
    required this.hrr60Bpm,
    required this.recoveryEtaH,
    required this.isFinal,
    required this.scoredAt,
    required this.sentAt,
  });
  final String id;
  final int startTs;
  final int endTs;
  final double strain;
  final double covered;

  /// Optional fields: null is unknown, never 0.
  final int? avgHr;
  final int? maxHr;

  /// Seconds in zones 1..5, all five or none.
  final List<int>? zoneS;
  final int? hrr60Bpm;
  final int? recoveryEtaH;
  final bool isFinal;
  final int scoredAt;
  final int sentAt;
}

final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
const int _skewSec = 300;
const int _maxSessionSec = 24 * 3600;

/// An optional whole number in [lo]..[hi]: absent (or null) is fine, anything
/// else that is not an int in range is bad. [bad] is set on a bad value.
int? _optInt(
  Map<String, Object?> m,
  String key,
  int lo,
  int hi,
  List<bool> bad,
) {
  if (!m.containsKey(key) || m[key] == null) return null;
  final v = m[key];
  if (v is! int || v < lo || v > hi) {
    bad.add(true);
    return null;
  }
  return v;
}

/// Null when [extras] satisfy the contract, else a short reason. `app` must be
/// `run` (the receiver's own): a `gym` payload is refused here, as the fixture
/// says.
String? validateSessionSynthesisExtras(
  Map<String, Object?> extras, {
  required DateTime now,
}) {
  final nowS = now.millisecondsSinceEpoch ~/ 1000;
  final v = extras['v'];
  if (v is! int || v != kSessionSynthesisVersion) return 'version';
  if (extras['app'] != 'run') return 'app';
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
  final bad = <bool>[];
  final avg = _optInt(extras, 'avg_hr', 30, 250, bad);
  final max = _optInt(extras, 'max_hr', 30, 250, bad);
  if (bad.isNotEmpty) return 'hr';
  if (avg != null && max != null && max < avg) return 'hr';
  _optInt(extras, 'hrr60_bpm', 0, 120, bad);
  if (bad.isNotEmpty) return 'hrr';
  _optInt(extras, 'recovery_eta_h', 0, 96, bad);
  if (bad.isNotEmpty) return 'eta';
  final zones = extras['zone_s'];
  if (extras.containsKey('zone_s') && zones != null) {
    if (zones is! List || zones.length != 5) return 'zone_s';
    var sum = 0;
    for (final z in zones) {
      if (z is! int || z < 0 || z > 86400) return 'zone_s';
      sum += z;
    }
    if (sum > (end - start) + 60) return 'zone_s';
  }
  if (extras['final'] is! bool) return 'final';
  return null;
}

/// The payload as a [SessionSynthesis], or null: contract-valid and for Run.
SessionSynthesis? decodeSessionSynthesis(
  Map<String, Object?> extras, {
  required DateTime now,
}) {
  if (validateSessionSynthesisExtras(extras, now: now) != null) return null;
  final strain = (extras['strain']! as num).toDouble();
  final zones = extras['zone_s'];
  return SessionSynthesis(
    id: extras['id']! as String,
    startTs: extras['start_ts']! as int,
    endTs: extras['end_ts']! as int,
    // -0.0 reads as 0.0: it must never show as "-0.0".
    strain: strain == 0 ? 0.0 : strain,
    covered: (extras['covered']! as num).toDouble(),
    avgHr: extras['avg_hr'] as int?,
    maxHr: extras['max_hr'] as int?,
    zoneS: zones is List ? List<int>.unmodifiable(zones.cast<int>()) : null,
    hrr60Bpm: extras['hrr60_bpm'] as int?,
    recoveryEtaH: extras['recovery_eta_h'] as int?,
    isFinal: extras['final']! as bool,
    scoredAt: extras['scored_at']! as int,
    sentAt: extras['sent_at']! as int,
  );
}

/// The fixture's merge rule: whether [incoming] replaces [stored]. A final
/// record is never replaced by a non-final one, whatever its `scored_at`;
/// otherwise the later `scored_at` wins, and an equal one goes to the later
/// arrival (which is [incoming]).
bool synthesisReplaces({
  required bool storedFinal,
  required int storedScoredAt,
  required bool incomingFinal,
  required int incomingScoredAt,
}) {
  if (storedFinal && !incomingFinal) return false;
  return incomingScoredAt >= storedScoredAt;
}

/// Native's synthesis queue behind its own MethodChannel (its own poke handler,
/// so it never replaces the strain one).
class ChannelSessionSynthesisTransport implements SessionStrainTransport {
  ChannelSessionSynthesisTransport();
  static const MethodChannel channel = MethodChannel(
    'app.runsupreme/session_synthesis',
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
