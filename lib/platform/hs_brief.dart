/// Health Supreme readiness brief, contract v1 (`readiness_brief_v1.json`).
///
/// Health Supreme caches a small brief of its own stored numbers (recovery,
/// HRV, sleep, strain target). Run reads it with one Binder call in Kotlin
/// and shows what is there. Read-only; nothing is computed here. Absent,
/// rejected, malformed or stale all mean "no brief": the caller shows what it
/// showed before Health Supreme existed.
library;

import 'package:flutter/services.dart';

import 'health_app.dart';

const int kHsBriefVersion = 1;

/// Older than this, the brief is not shown (18 h).
const int kHsBriefStaleSeconds = 64800;

/// An `as_of` further ahead than this is a clock that cannot be trusted.
const int kHsBriefFutureSlackSeconds = 300;

class HsBrief {
  const HsBrief({
    required this.asOf,
    required this.deriveVersion,
    this.recoveryPct,
    this.hrvMs,
    this.hrvDeltaPct,
    this.sleepMin,
    this.sleepDebtMin,
    this.strainToday,
    this.strainLo,
    this.strainHi,
    this.illnessWatch,
    this.maxHrUsed,
    this.restingHr,
    this.readinessDay,
    this.scoreDay,
    this.score,
    this.scoreDelta,
  });

  /// Epoch seconds when Health Supreme wrote its cache.
  final int asOf;
  final int deriveVersion;
  final int? recoveryPct;
  final double? hrvMs;
  final double? hrvDeltaPct;
  final int? sleepMin;
  final int? sleepDebtMin;
  final double? strainToday;
  final double? strainLo;
  final double? strainHi;

  /// Null is unknown, never "no".
  final bool? illnessWatch;
  final int? maxHrUsed;
  final int? restingHr;

  /// The local day (yyyy-mm-dd) whose morning recovery, HRV, sleep, sleep debt,
  /// strain range and illness watch are about. Null: an older Health Supreme.
  final String? readinessDay;

  /// The local day (yyyy-mm-dd) the Progress score belongs to. Null: this
  /// Health Supreme sends no score at all. Set with [score] null: none that day.
  final String? scoreDay;
  final int? score;

  /// [score] against the one seven days before.
  final int? scoreDelta;
}

class _Bad implements Exception {
  const _Bad();
}

/// A whole number from [v] (an int, or a double with no fraction), else
/// [_Bad]. Absent (null) is null.
int? _int(Object? v, int lo, int hi) {
  if (v == null) return null;
  final n = v is int
      ? v
      : (v is double && v.isFinite && v == v.truncateToDouble()
            ? v.toInt()
            : null);
  if (n == null || n < lo || n > hi) throw const _Bad();
  return n;
}

/// A finite number in [lo]..[hi] ([loOpen]: lo itself is refused).
double? _num(Object? v, double lo, double hi, {bool loOpen = false}) {
  if (v == null) return null;
  if (v is! num || !v.isFinite) throw const _Bad();
  final d = v.toDouble();
  if (d > hi || d < lo || (loOpen && d == lo)) throw const _Bad();
  return d;
}

final RegExp _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A real calendar day written yyyy-mm-dd, else [_Bad]. Absent is null.
String? _day(Object? v) {
  if (v == null) return null;
  if (v is! String || !_dayPattern.hasMatch(v)) throw const _Bad();
  final d = DateTime.tryParse('${v}T00:00:00Z');
  if (d == null || !d.toIso8601String().startsWith(v)) throw const _Bad();
  return v;
}

/// The brief in [reply], or null when it is refused whole: not `ok`, an
/// unknown version, a missing required field, a wrong type, a value out of
/// range, or a broken pair. Unknown extra keys are ignored.
HsBrief? parseHsBrief(Map<Object?, Object?> reply) {
  try {
    if (reply['ok'] != true) return null;
    if (reply['v'] != kHsBriefVersion) return null;
    final asOf = _int(reply['as_of'], 1000000000, 4000000000);
    final derive = _int(reply['derive_version'], 0, 0x7fffffff);
    if (asOf == null || derive == null) return null;
    final lo = _num(reply['strain_lo'], 0, 21);
    final hi = _num(reply['strain_hi'], 0, 21);
    if ((lo == null) != (hi == null)) return null;
    if (lo != null && hi != null && lo > hi) return null;
    final maxHr = _int(reply['max_hr_used'], 100, 230);
    final rest = _int(reply['resting_hr'], 25, 120);
    if (maxHr != null && rest != null && rest >= maxHr) return null;
    final ill = reply['illness_watch'];
    if (ill != null && ill is! bool) return null;
    final morning = _day(reply['readiness_day']);
    final day = _day(reply['score_day']);
    final score = _int(reply['score'], 0, 100);
    final delta = _int(reply['score_delta'], -100, 100);
    final parts = _int(reply['score_parts'], 0, 10);
    final of = _int(reply['score_of'], 1, 10);
    if (score != null && day == null) return null;
    if (delta != null && score == null) return null;
    if ((parts == null) != (of == null)) return null;
    if (parts != null && (day == null || parts > of!)) return null;
    return HsBrief(
      asOf: asOf,
      deriveVersion: derive,
      recoveryPct: _int(reply['recovery_pct'], 0, 100),
      hrvMs: _num(reply['hrv_ms'], 0, 400, loOpen: true),
      hrvDeltaPct: _num(reply['hrv_delta_pct'], -100, 300),
      sleepMin: _int(reply['sleep_min'], 0, 1440),
      sleepDebtMin: _int(reply['sleep_debt_min'], 0, 1440),
      strainToday: _num(reply['strain_today'], 0, 21),
      strainLo: lo,
      strainHi: hi,
      illnessWatch: ill as bool?,
      maxHrUsed: maxHr,
      restingHr: rest,
      readinessDay: morning,
      scoreDay: day,
      score: score,
      scoreDelta: delta,
    );
  } on _Bad {
    return null;
  }
}

/// Stale: older than 18 h, or stamped more than 5 minutes in the future.
bool hsBriefStale(HsBrief b, DateTime now) {
  final n = now.millisecondsSinceEpoch ~/ 1000;
  return n - b.asOf > kHsBriefStaleSeconds ||
      b.asOf > n + kHsBriefFutureSlackSeconds;
}

String _localDay(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}';

/// [b] with only what is about [now]'s own day: Health Supreme sends
/// yesterday's morning figures until last night has settled, and a brief can
/// be read after midnight. The score keeps its own day beside it.
HsBrief hsBriefForToday(HsBrief b, DateTime now) {
  final today = _localDay(now.toLocal());
  final written = _localDay(DateTime.fromMillisecondsSinceEpoch(b.asOf * 1000));
  final morning = (b.readinessDay ?? written) == today;
  final strain = written == today;
  if (morning && strain) return b;
  return HsBrief(
    asOf: b.asOf,
    deriveVersion: b.deriveVersion,
    recoveryPct: morning ? b.recoveryPct : null,
    hrvMs: morning ? b.hrvMs : null,
    hrvDeltaPct: morning ? b.hrvDeltaPct : null,
    sleepMin: morning ? b.sleepMin : null,
    sleepDebtMin: morning ? b.sleepDebtMin : null,
    strainToday: strain ? b.strainToday : null,
    strainLo: morning ? b.strainLo : null,
    strainHi: morning ? b.strainHi : null,
    illnessWatch: morning ? b.illnessWatch : null,
    maxHrUsed: b.maxHrUsed,
    restingHr: b.restingHr,
    readinessDay: b.readinessDay,
    scoreDay: b.scoreDay,
    score: b.score,
    scoreDelta: b.scoreDelta,
  );
}

/// Where the raw reply comes from (the platform channel, or a fake).
abstract class HsBriefTransport {
  /// The provider's reply as a map, or null when there is none (Health
  /// Supreme absent, or it did not answer).
  Future<Map<Object?, Object?>?> fetch();
}

class ChannelHsBriefTransport implements HsBriefTransport {
  const ChannelHsBriefTransport();

  @override
  Future<Map<Object?, Object?>?> fetch() async {
    try {
      final r = await HealthApp.channel.invokeMethod<Map<Object?, Object?>>(
        'readinessBrief',
      );
      return r;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

/// Reads the brief; null in every case where there is nothing honest to show.
class HsBriefReader {
  HsBriefReader({HsBriefTransport? transport, DateTime Function()? now})
    : _transport = transport ?? const ChannelHsBriefTransport(),
      _now = now ?? DateTime.now;

  final HsBriefTransport _transport;
  final DateTime Function() _now;

  Future<HsBrief?> read() async {
    try {
      final reply = await _transport.fetch();
      if (reply == null) return null;
      final b = parseHsBrief(reply);
      if (b == null || hsBriefStale(b, _now())) return null;
      return hsBriefForToday(b, _now());
    } catch (_) {
      return null;
    }
  }
}

/// True when the brief says to ease off: recovery under 40 %, or the illness
/// watch is on.
bool hsBriefTakeItEasy(HsBrief b) =>
    b.illnessWatch == true || (b.recoveryPct != null && b.recoveryPct! < 40);

/// One plain line for Home, or null when the brief holds no recovery, HRV,
/// sleep or illness flag (the caller then shows its old line).
String? hsReadinessLine(HsBrief b) {
  final parts = <String>[];
  final rec = b.recoveryPct;
  if (rec != null) parts.add('recovery $rec%');
  final hrv = b.hrvDeltaPct?.round();
  if (hrv != null && hrv != 0) {
    parts.add('HRV ${hrv > 0 ? 'up' : 'down'} ${hrv.abs()}%');
  }
  final sleep = b.sleepMin;
  if (sleep != null && sleep > 0) {
    parts.add(
      'slept ${sleep ~/ 60}h ${(sleep % 60).toString().padLeft(2, '0')}m',
    );
  }
  if (b.illnessWatch == true) {
    parts.add(parts.isEmpty ? 'illness watch is on' : 'illness watch on');
  }
  final easy = hsBriefTakeItEasy(b);
  if (parts.isEmpty && !easy) return null;
  final body = parts.join(', ');
  final text = easy ? 'Take it easy: $body' : body;
  return text[0].toUpperCase() + text.substring(1);
}
