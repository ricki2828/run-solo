import 'dart:convert';

import '../engine/live_figures.dart' show FiredNudge;
import '../run_mode.dart';
import 'session_spec.dart';

/// Thrown by the codec when a run file or sidecar does not match a schema
/// this build can read.
class RunFileFormatException implements Exception {
  RunFileFormatException(this.message);
  final String message;

  @override
  String toString() => 'RunFileFormatException: $message';
}

/// The file was written by a newer app (schema above 1 or a key this
/// version does not know). The import screen should say "made by a newer
/// version", not "malformed".
class RunFileNewerVersionException extends RunFileFormatException {
  RunFileNewerVersionException(super.message);
}

/// Where a run's elevation came from: the phone's barometer (shape) anchored
/// by GPS (level), or GPS altitude alone on a phone with no barometer. GPS-only
/// is noisier, so its climb threshold is larger.
enum ElevSource { baro, gps }

/// Distance units chosen at Start; only affects display, never storage.
enum Units { km, mi }

/// The Phase 2 4x4 preset: the schema ≤ 2 `preset` header, and the
/// detector's view of a uniform time session ([SessionSpec.legacyPreset])
/// until the generalised detector (Phase 3 I3). Never written by schema 3.
class Preset {
  const Preset({
    required this.reps,
    required this.workSeconds,
    required this.recoverySeconds,
  });

  final int reps;
  final int workSeconds;
  final int recoverySeconds;

  /// The v1 default: 4 x 4:00 work / 3:00 recovery.
  static const Preset standard = Preset(
    reps: 4,
    workSeconds: 240,
    recoverySeconds: 180,
  );

  Map<String, Object?> toJson() => {
    'reps': reps,
    'workSeconds': workSeconds,
    'recoverySeconds': recoverySeconds,
  };

  factory Preset.fromJson(Map<String, Object?> json) {
    final reps = _readInt(json, 'reps');
    final work = _readInt(json, 'workSeconds');
    final recovery = _readInt(json, 'recoverySeconds');
    if (reps < 3 || reps > 6) {
      throw RunFileFormatException('preset.reps must be 3..6, got $reps');
    }
    if (work <= 0 || recovery <= 0) {
      throw RunFileFormatException('preset durations must be positive');
    }
    return Preset(reps: reps, workSeconds: work, recoverySeconds: recovery);
  }

  @override
  bool operator ==(Object other) =>
      other is Preset &&
      other.reps == reps &&
      other.workSeconds == workSeconds &&
      other.recoverySeconds == recoverySeconds;

  @override
  int get hashCode => Object.hash(reps, workSeconds, recoverySeconds);

  @override
  String toString() => 'Preset($reps x ${workSeconds}s/${recoverySeconds}s)';
}

/// How a lap boundary came to exist. `pause` laps are the recorder's bookkeeping
/// around a pause and are dropped by the detector (plan §5).
enum LapKind { manual, auto, pause }

/// One lap as recorded: `[t0, t1)` in ms since run start, `[d0, d1]` in metres.
class Lap {
  const Lap({
    required this.index,
    required this.t0Ms,
    required this.t1Ms,
    required this.d0M,
    required this.d1M,
    required this.kind,
  });

  final int index;
  final int t0Ms;
  final int t1Ms;
  final double d0M;
  final double d1M;
  final LapKind kind;

  int get durationMs => t1Ms - t0Ms;
  double get distanceM => d1M - d0M;

  Lap copyWith({
    int? index,
    int? t0Ms,
    int? t1Ms,
    double? d0M,
    double? d1M,
    LapKind? kind,
  }) => Lap(
    index: index ?? this.index,
    t0Ms: t0Ms ?? this.t0Ms,
    t1Ms: t1Ms ?? this.t1Ms,
    d0M: d0M ?? this.d0M,
    d1M: d1M ?? this.d1M,
    kind: kind ?? this.kind,
  );

  Map<String, Object?> toJson() => {
    'i': index,
    't0': t0Ms,
    't1': t1Ms,
    'd0': _num(d0M),
    'd1': _num(d1M),
    'kind': kind.name,
  };

  factory Lap.fromJson(Map<String, Object?> json) {
    final kindName = json['kind'];
    final kind = LapKind.values.cast<LapKind?>().firstWhere(
      (k) => k!.name == kindName,
      orElse: () => null,
    );
    if (kind == null) {
      throw RunFileFormatException('lap.kind must be manual|auto|pause');
    }
    final lap = Lap(
      index: _readInt(json, 'i'),
      t0Ms: _readInt(json, 't0'),
      t1Ms: _readInt(json, 't1'),
      d0M: _readDouble(json, 'd0'),
      d1M: _readDouble(json, 'd1'),
      kind: kind,
    );
    if (lap.t1Ms < lap.t0Ms) {
      throw RunFileFormatException('lap ${lap.index}: t1 < t0');
    }
    if (lap.d1M < lap.d0M) {
      throw RunFileFormatException('lap ${lap.index}: d1 < d0');
    }
    return lap;
  }
}

/// A closed time span in ms since run start. Used for `pauses[]` and `gaps[]`.
///
/// A pause the recorder made itself when the runner stopped (auto-pause) is
/// written `[t0, t1, "auto"]`; a pause the runner made, and every pause in a
/// file written before auto-pause, is `[t0, t1]` ([auto] false). Both are
/// paused time everywhere: moving time, lap paces and HR leave them out.
class Span {
  const Span(this.t0Ms, this.t1Ms, {this.auto = false});
  final int t0Ms;
  final int t1Ms;

  /// Made by auto-pause, not by the runner. Only `pauses[]` has these.
  final bool auto;

  int get durationMs => t1Ms - t0Ms;

  bool overlaps(int aMs, int bMs) => t0Ms < bMs && t1Ms > aMs;

  List<Object> toJson() => auto ? [t0Ms, t1Ms, autoKind] : [t0Ms, t1Ms];

  /// The third element of an auto-pause span.
  static const String autoKind = 'auto';

  factory Span.fromJson(Object? json) {
    if (json is! List ||
        !(json.length == 2 || (json.length == 3 && json[2] == autoKind)) ||
        json[0] is! int ||
        json[1] is! int) {
      throw RunFileFormatException(
        'span must be [t0, t1] ints, or [t0, t1, "auto"]',
      );
    }
    final s = Span(json[0] as int, json[1] as int, auto: json.length == 3);
    if (s.t1Ms < s.t0Ms) throw RunFileFormatException('span t1 < t0');
    return s;
  }

  @override
  bool operator ==(Object other) =>
      other is Span &&
      other.t0Ms == t0Ms &&
      other.t1Ms == t1Ms &&
      other.auto == auto;

  @override
  int get hashCode => Object.hash(t0Ms, t1Ms, auto);
}

/// One 1 Hz sample: `[t, lat, lon, alt, acc, speed, dist, hr]`, plus a ninth
/// `elev` element from schema 5 when there is one. `lat`/`lon` are null when
/// there is no fix; `hr` is null when no strap (never 0). `distM` is the
/// recorder's cumulative distance over accepted points. `elevM` is the
/// phone's fused elevation (barometer shape, GPS level; or smoothed GPS
/// altitude when the phone has no barometer, see `RunFile.elevSrc`), while
/// `altM` stays the raw GPS altitude.
class Sample {
  const Sample({
    required this.tMs,
    this.lat,
    this.lon,
    this.altM,
    this.accM,
    this.speedMps,
    required this.distM,
    this.hr,
    this.elevM,
  });

  final int tMs;
  final double? lat;
  final double? lon;
  final double? altM;
  final double? accM;
  final double? speedMps;
  final double distM;
  final int? hr;

  /// Fused elevation in metres, null when the recorder had none at this tick.
  final double? elevM;

  bool get hasFix => lat != null && lon != null;

  Sample copyWith({
    int? tMs,
    Object? lat = _unset,
    Object? lon = _unset,
    Object? altM = _unset,
    Object? accM = _unset,
    Object? speedMps = _unset,
    double? distM,
    Object? hr = _unset,
    Object? elevM = _unset,
  }) => Sample(
    tMs: tMs ?? this.tMs,
    lat: identical(lat, _unset) ? this.lat : lat as double?,
    lon: identical(lon, _unset) ? this.lon : lon as double?,
    altM: identical(altM, _unset) ? this.altM : altM as double?,
    accM: identical(accM, _unset) ? this.accM : accM as double?,
    speedMps: identical(speedMps, _unset) ? this.speedMps : speedMps as double?,
    distM: distM ?? this.distM,
    hr: identical(hr, _unset) ? this.hr : hr as int?,
    elevM: identical(elevM, _unset) ? this.elevM : elevM as double?,
  );

  List<Object?> toJson() => [
    tMs,
    _numOrNull(lat, 6),
    _numOrNull(lon, 6),
    _numOrNull(altM, 1),
    _numOrNull(accM, 1),
    _numOrNull(speedMps, 2),
    _num(distM),
    hr,
    if (elevM != null) _numOrNull(elevM, 1),
  ];

  factory Sample.fromJson(Object? json) {
    if (json is! List || (json.length != 8 && json.length != 9)) {
      throw RunFileFormatException('sample must have 8 fields, or 9 with elev');
    }
    final t = json[0];
    if (t is! int) throw RunFileFormatException('sample.t must be int');
    final dist = json[6];
    if (dist is! num) throw RunFileFormatException('sample.dist must be num');
    final hr = json[7];
    if (hr != null && hr is! int) {
      throw RunFileFormatException('sample.hr must be int or null');
    }
    if (hr is int && hr <= 0) {
      throw RunFileFormatException('sample.hr must be > 0 or null');
    }
    double? optNum(int i, String name) {
      final v = json[i];
      if (v == null) return null;
      if (v is! num) throw RunFileFormatException('sample.$name must be num');
      return v.toDouble();
    }

    final lat = optNum(1, 'lat');
    final lon = optNum(2, 'lon');
    if ((lat == null) != (lon == null)) {
      throw RunFileFormatException('sample lat/lon must both be set or null');
    }
    return Sample(
      tMs: t,
      lat: lat,
      lon: lon,
      altM: optNum(3, 'alt'),
      accM: optNum(4, 'acc'),
      speedMps: optNum(5, 'speed'),
      distM: dist.toDouble(),
      hr: hr as int?,
      elevM: json.length == 9 ? optNum(8, 'elev') : null,
    );
  }
}

const _unset = Object();

/// A point of a followed route in the run file: `[lat, lon]` or `[lat, lon, ele]`.
class RouteVertex {
  const RouteVertex(this.lat, this.lon, [this.ele]);
  final double lat;
  final double lon;
  final double? ele;

  List<double> toJson() => [lat, lon, ?ele];

  factory RouteVertex.fromJson(Object? json) {
    if (json is! List ||
        !(json.length == 2 || json.length == 3) ||
        json.any((e) => e is! num)) {
      throw RunFileFormatException('route point must be [lat, lon(, ele)]');
    }
    return RouteVertex(
      (json[0] as num).toDouble(),
      (json[1] as num).toDouble(),
      json.length == 3 ? (json[2] as num).toDouble() : null,
    );
  }
}

/// The route a run followed (schema 7): the planned line as the recorder had
/// it (so the run keeps it if the library entry goes) and the stretches the
/// run spent off it. [offRoute] spans are on the run's timeline, like pauses.
/// Optional key `route`, written only when the run followed one.
class FollowedRoute {
  const FollowedRoute({
    required this.id,
    required this.name,
    required this.points,
    this.offRoute = const [],
  });

  final String id;
  final String name;
  final List<RouteVertex> points;
  final List<Span> offRoute;

  bool get hasElevation =>
      points.isNotEmpty && points.every((p) => p.ele != null);

  /// How many times the run left the route, and for how long in all.
  int get offRouteCount => offRoute.length;
  int get offRouteMs => offRoute.fold(0, (a, s) => a + s.durationMs);

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'pts': [for (final p in points) p.toJson()],
    'off': [for (final s in offRoute) s.toJson()],
  };

  static const Set<String> _keys = {'id', 'name', 'pts', 'off'};

  factory FollowedRoute.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw RunFileFormatException('route must be an object');
    }
    for (final k in json.keys) {
      if (!_keys.contains(k)) {
        throw RunFileNewerVersionException('unknown route key "$k"');
      }
    }
    final id = json['id'];
    final name = json['name'];
    final pts = json['pts'];
    final off = json['off'];
    if (id is! String || name is! String || pts is! List || pts.length < 2) {
      throw RunFileFormatException('route needs id, name and 2+ points');
    }
    if (off is! List) throw RunFileFormatException('route off must be a list');
    return FollowedRoute(
      id: id,
      name: name,
      points: [for (final p in pts) RouteVertex.fromJson(p)],
      offRoute: [for (final s in off) Span.fromJson(s)],
    );
  }
}

/// The run file (plan §4, §18.7). Written by Kotlin at `stop()` as schema
/// [schema]; this reader accepts every schema from 1 up to it.
///
/// Schema history:
/// - 1: `mode` ∈ {fourByFour, free}; `free` was the lap-capable mode.
/// - 2: `mode` ∈ {fourByFour, laps, free, cooper}; keys unchanged. A
///   schema-1 `free` decodes as [RunMode.laps] (§18.7 B1).
/// - 3 (Phase 3 §3.8): `mode` ∈ {intervals, laps, free, cooper}; `preset`
///   is replaced by `session` (an expanded [SessionSpec]). Older files map
///   forward on read: `fourByFour` + `preset` → `intervals` + the
///   norwegian-4x4 session; `fourByFour` with no preset (by-feel) →
///   `intervals` with no session (still by-feel); `cooper` → the Cooper
///   session. The file is rewritten as schema 3 only when something else
///   writes it (lazy, as schema 1 → 2 was).
/// - 4 (auto-pause): a `pauses[]` entry may be `[t0, t1, "auto"]`, a pause
///   the recorder made when the runner stopped ([Span.auto]). Every other key
///   is schema 3's, so a schema-3 file reads as-is (all its pauses manual).
///   The bump makes an older build say "newer app" instead of failing on the
///   three-element span.
/// - 5 (elevation): a sample may carry a ninth element, the fused elevation
///   in metres ([Sample.elevM]), and the file may carry `elev_src` (`baro` or
///   `gps`), written only when some sample has an elevation. Every other key
///   is schema 4's, so a schema-4 file reads as-is (no elevation).
/// - 7 (followed route): the file may carry `route`, the route the run
///   followed ([FollowedRoute]: its planned points and the spans spent off
///   it), written only when the run followed one. Every other key is schema
///   6's, so a schema-6 file reads as-is (no route).
/// - 6 (trail): `mode` may be `trail` (a Free run on hills and dirt: no laps,
///   no session). Every other key is schema 5's, so a schema-5 file reads
///   as-is. The bump makes an older build say "newer app" instead of
///   refusing the unknown mode name.
/// - 8 (watch run): the file may carry `watch` ([WatchInfo]: the Garmin
///   watch model and the track sample-rate steps), written only for a run a
///   watch recorded, and only such a run is written as schema 8; a
///   phone-recorded run stays schema 7. Every other key is schema 7's, so a
///   schema-7 file reads as-is (no watch). An older build says "newer app"
///   on a watch run only.
class RunFile {
  RunFile({
    required this.id,
    required this.device,
    required this.app,
    required this.start,
    required this.end,
    required this.tz,
    required this.mode,
    this.session,
    required this.units,
    required this.laps,
    this.pauses = const [],
    this.gaps = const [],
    required this.samples,
    this.nudgesFired = const [],
    this.elevSrc,
    this.route,
    this.coach,
    this.watch,
    this.treadmillDistanceM,
    this.treadmillMarks = const [],
    this.treadmillInclinePct,
    this.voice = const [],
    this.readSchema = schema,
  });

  /// The newest schema this build reads, and the one it writes for a run with
  /// [voice] rows.
  static const int schema = 10;

  /// The schema of a run with no `voice` rows, `watch` block or belt, so a
  /// build from before those still reads it. The phone recorder notes the
  /// audio state at Start, so its own new runs carry voice rows and are 10.
  static const int phoneSchema = 7;

  /// The schema [toJson] writes for this run: 10 with voice rows, else 9 on a
  /// treadmill, 8 with a watch block, else 7.
  int get writeSchema => voice.isNotEmpty
      ? schema
      : (onTreadmill ? 9 : (watch != null ? 8 : phoneSchema));

  /// The lowest schema this build reads (every older one is mapped forward).
  static const int minReadSchema = 1;

  /// The schema the decoded bytes carried (1..3); [schema] for a run built
  /// in memory. Not serialised: [toJson] writes [writeSchema]. The store
  /// uses it to know a file was migrated on read.
  final int readSchema;

  final String id;
  final String device;
  final String app;
  final DateTime start;
  final DateTime end;
  final String tz;
  final RunMode mode;

  /// The structured session (intervals, cooper, fartlek-laps); null for
  /// laps, free and a by-feel 4x4.
  final SessionSpec? session;
  final Units units;

  /// The detector's legacy view of [session] (uniform time sessions only);
  /// null for by-feel and for sessions the Phase 2 detector cannot match.
  Preset? get preset => session?.legacyPreset;
  final List<Lap> laps;
  final List<Span> pauses;
  final List<Span> gaps;

  /// The nudges the recorder spoke (the journal's `cue_fired` nudge lines,
  /// copied at finalise): CR1 blocks them on the next run of the board.
  /// Optional key `nudges_fired`, written only when there are some, so a
  /// run without nudges is byte-for-byte what schema 3 always wrote.
  final List<FiredNudge> nudgesFired;

  /// Where the samples' elevation mostly came from (the phone's barometer or
  /// smoothed GPS altitude); null when no sample has one. Optional key
  /// `elev_src`.
  final ElevSource? elevSrc;

  /// The route this run followed, null when it followed none. Optional key
  /// `route`.
  final FollowedRoute? route;

  /// The pre-run choice and the chase lines said under it; null when the
  /// runner was not asked. Optional key `coach`.
  final CoachLog? coach;

  /// The Garmin watch that recorded this run and how its track was sampled,
  /// null for a phone-recorded run. Optional key `watch`.
  final WatchInfo? watch;
  final List<Sample> samples;

  int get elapsedMs => samples.isEmpty ? 0 : samples.last.tMs;

  final double? treadmillDistanceM;

  /// Treadmill distance markers, in order; empty on other runs and on files
  /// written before markers (they load unchanged).
  final List<TreadmillMark> treadmillMarks;

  /// A session (intervals, the 12-minute test) run on a treadmill: the
  /// incline in percent (0 = flat, 3 stands for "3 or more"). Null = not a
  /// treadmill session; a free treadmill run ([RunMode.treadmill]) may carry
  /// it too. Optional key `treadmillInclinePct`, schema 9.
  final double? treadmillInclinePct;

  /// Recorded with no GPS on a treadmill: a free treadmill run, or a session
  /// run on the belt. Its distance is typed in, never measured.
  bool get onTreadmill =>
      mode == RunMode.treadmill || treadmillInclinePct != null;

  double get distanceM =>
      treadmillDistanceM ?? (samples.isEmpty ? 0 : samples.last.distM);

  /// What became of every spoken line, for diagnosing a silent run; written
  /// by the recorder only. Key `voice`, `[[t, tag, outcome]]`.
  final List<VoiceNote> voice;

  bool get hasHr => samples.any((s) => s.hr != null);

  RunFile copyWith({
    String? id,
    RunMode? mode,
    Object? session = _unset,
    List<Lap>? laps,
    List<Span>? pauses,
    List<Span>? gaps,
    List<Sample>? samples,
    List<FiredNudge>? nudgesFired,
    Object? elevSrc = _unset,
    Object? route = _unset,
    Object? coach = _unset,
    Object? watch = _unset,
  }) => RunFile(
    treadmillDistanceM: treadmillDistanceM,
    treadmillMarks: treadmillMarks,
    treadmillInclinePct: treadmillInclinePct,
    voice: voice,
    id: id ?? this.id,
    device: device,
    app: app,
    start: start,
    end: end,
    tz: tz,
    mode: mode ?? this.mode,
    session: identical(session, _unset)
        ? this.session
        : session as SessionSpec?,
    units: units,
    laps: laps ?? this.laps,
    pauses: pauses ?? this.pauses,
    gaps: gaps ?? this.gaps,
    samples: samples ?? this.samples,
    nudgesFired: nudgesFired ?? this.nudgesFired,
    elevSrc: identical(elevSrc, _unset) ? this.elevSrc : elevSrc as ElevSource?,
    route: identical(route, _unset) ? this.route : route as FollowedRoute?,
    coach: identical(coach, _unset) ? this.coach : coach as CoachLog?,
    watch: identical(watch, _unset) ? this.watch : watch as WatchInfo?,
  );

  Map<String, Object?> toJson() => {
    'schema': writeSchema,
    'id': id,
    'device': device,
    'app': app,
    'start': start.toUtc().toIso8601String(),
    'end': end.toUtc().toIso8601String(),
    'tz': tz,
    'mode': mode.name,
    if (treadmillDistanceM != null) 'treadmillDistanceM': treadmillDistanceM,
    if (treadmillInclinePct != null) 'treadmillInclinePct': treadmillInclinePct,
    if (treadmillMarks.isNotEmpty)
      'treadmillMarks': treadmillMarks.map((m) => m.toJson()).toList(),
    'session': session?.toJson(),
    'units': units.name,
    'laps': laps.map((l) => l.toJson()).toList(),
    'pauses': pauses.map((p) => p.toJson()).toList(),
    'gaps': gaps.map((g) => g.toJson()).toList(),
    'samples': samples.map((s) => s.toJson()).toList(),
    if (elevSrc != null) 'elev_src': elevSrc!.name,
    if (nudgesFired.isNotEmpty)
      'nudges_fired': [for (final n in nudgesFired) n.toJson()],
    if (route != null) 'route': route!.toJson(),
    if (coach != null) 'coach': coach!.toJson(),
    if (voice.isNotEmpty) 'voice': [for (final v in voice) v.toJson()],
    if (watch != null) 'watch': watch!.toJson(),
  };

  /// Strict: unknown schema, unknown or missing keys, wrong types, naive
  /// timestamps, unordered samples or overlapping laps all throw
  /// [RunFileFormatException]. Laps past the last sample are allowed (an
  /// imported watch file may end its last lap after its last trackpoint).
  static const Set<String> _keys = {
    'schema',
    'id',
    'device',
    'app',
    'start',
    'end',
    'tz',
    'mode',
    'session',
    'units',
    'laps',
    'pauses',
    'gaps',
    'samples',
    'elev_src',
    'nudges_fired',
    'route',
    'coach',
    'watch',
    'treadmillDistanceM',
    'treadmillMarks',
    'treadmillInclinePct',
    'voice',
  };

  factory RunFile.fromJson(Map<String, Object?> json) {
    final schemaValue = json['schema'];
    if (schemaValue is int && schemaValue > schema) {
      throw RunFileNewerVersionException(
        'schema $schemaValue is newer than $schema',
      );
    }
    if (schemaValue is! int || schemaValue < minReadSchema) {
      throw RunFileFormatException('schema must be $minReadSchema..$schema');
    }
    // Strict: an unknown key means a newer writer; refuse rather than drop
    // it silently (the store keeps the original bytes for export anyway).
    for (final k in json.keys) {
      // Schema ≤ 2 wrote `preset` where schema 3 writes `session`.
      final known = schemaValue <= 2
          ? (k == 'preset' || (k != 'session' && _keys.contains(k)))
          : _keys.contains(k);
      if (!known) {
        throw RunFileNewerVersionException('unknown key "$k"');
      }
    }
    if (json['watch'] != null && schemaValue < 8) {
      throw RunFileFormatException('watch needs schema 8, got $schemaValue');
    }
    final id = _readString(json, 'id');
    if (!idPattern.hasMatch(id)) {
      throw RunFileFormatException('id must be a filename-safe token');
    }
    if (json['voice'] != null && schemaValue < 10) {
      throw RunFileFormatException('voice needs schema 10, got $schemaValue');
    }
    final mode = RunMode.decode(_readString(json, 'mode'), schema: schemaValue);
    if ((mode == RunMode.treadmill ||
            json['treadmillDistanceM'] != null ||
            json['treadmillInclinePct'] != null) &&
        schemaValue < 9) {
      throw RunFileFormatException('treadmill needs schema 9');
    }
    final incline = RunFileCodec._treadmillIncline(json);
    final onBelt = mode == RunMode.treadmill || incline != null;
    final unitsName = _readString(json, 'units');
    final units = Units.values.cast<Units?>().firstWhere(
      (u) => u!.name == unitsName,
      orElse: () => null,
    );
    if (units == null) throw RunFileFormatException('units must be km|mi');
    final session = _decodeSession(json, schemaValue, mode);
    // A repeated or out-of-order `t` is one bad line from the writer, not a
    // reason to make the whole run unreadable: drop it and keep the first.
    final samples = <Sample>[];
    for (final raw in _readList(json, 'samples')) {
      final sample = Sample.fromJson(raw);
      if (samples.isNotEmpty && sample.tMs <= samples.last.tMs) continue;
      if (samples.isNotEmpty && sample.distM < samples.last.distM) {
        throw RunFileFormatException('sample dist must be non-decreasing');
      }
      samples.add(sample);
    }
    final laps = _readList(
      json,
      'laps',
    ).map((l) => Lap.fromJson(_asMap(l, 'lap'))).toList();
    for (var i = 0; i < laps.length; i++) {
      if (laps[i].index != i) {
        throw RunFileFormatException('laps must be indexed 0..n-1 in order');
      }
      if (i > 0 && laps[i].t0Ms < laps[i - 1].t1Ms) {
        throw RunFileFormatException('laps must not overlap');
      }
    }
    return RunFile(
      id: id,
      device: _readString(json, 'device'),
      app: _readString(json, 'app'),
      start: _readDateTime(json, 'start'),
      end: _readDateTime(json, 'end'),
      tz: _readString(json, 'tz'),
      mode: mode,
      session: session,
      units: units,
      laps: laps,
      pauses: _readList(json, 'pauses').map(Span.fromJson).toList(),
      gaps: _readList(json, 'gaps').map(Span.fromJson).toList(),
      samples: samples,
      nudgesFired: _readNudges(json['nudges_fired']),
      elevSrc: _readElevSrc(json['elev_src']),
      route: json['route'] == null
          ? null
          : FollowedRoute.fromJson(json['route']),
      coach: json['coach'] == null ? null : CoachLog.fromJson(json['coach']),
      watch: json['watch'] == null ? null : WatchInfo.fromJson(json['watch']),
      treadmillDistanceM: RunFileCodec._treadmillDistance(json, onBelt),
      treadmillMarks: RunFileCodec._treadmillMarks(json, onBelt),
      treadmillInclinePct: incline,
      voice: _readVoice(json['voice']),
      readSchema: schemaValue,
    );
  }

  static List<VoiceNote> _readVoice(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List) throw RunFileFormatException('voice must be a list');
    return [for (final v in raw) VoiceNote.fromJson(v)];
  }

  static ElevSource? _readElevSrc(Object? raw) {
    if (raw == null) return null;
    final src = ElevSource.values.cast<ElevSource?>().firstWhere(
      (e) => e!.name == raw,
      orElse: () => null,
    );
    if (src == null) throw RunFileFormatException('elev_src must be baro|gps');
    return src;
  }

  static List<FiredNudge> _readNudges(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List) {
      throw RunFileFormatException('nudges_fired must be a list');
    }
    try {
      return [for (final n in raw) FiredNudge.fromJson(n)];
    } catch (e) {
      throw RunFileFormatException('nudges_fired: $e');
    }
  }

  /// Schema 3 reads `session`; schema ≤ 2 maps `preset` forward (plan §3.8).
  static SessionSpec? _decodeSession(
    Map<String, Object?> json,
    int schemaValue,
    RunMode mode,
  ) {
    if (schemaValue >= 3) {
      final raw = json['session'];
      if (raw == null) {
        if (mode == RunMode.cooper) {
          throw RunFileFormatException('a cooper run needs its session');
        }
        return null;
      }
      final spec = SessionSpec.fromJson(_asMap(raw, 'session'));
      final ok = switch (mode) {
        RunMode.intervals || RunMode.cooper => spec.steps.isNotEmpty,
        RunMode.laps =>
          spec.templateId == SessionSpec.fartlekId ||
              spec.templateId == SessionSpec.broncoId,
        RunMode.free || RunMode.treadmill || RunMode.trail => false,
      };
      if (!ok) {
        throw RunFileFormatException(
          'session ${spec.templateId} does not fit mode ${mode.name}',
        );
      }
      return spec;
    }
    final presetJson = json['preset'];
    if (presetJson != null && presetJson is! Map<String, Object?>) {
      throw RunFileFormatException('preset must be an object or null');
    }
    return switch (mode) {
      // A by-feel 4x4 (no preset) stays by-feel: no session.
      RunMode.intervals =>
        presetJson == null
            ? null
            : SessionSpec.fromLegacyPreset(
                Preset.fromJson(presetJson as Map<String, Object?>),
              ),
      RunMode.cooper => SessionSpec.cooper,
      // A preset on a Laps/Free file was never written; ignore it as before.
      RunMode.laps ||
      RunMode.free ||
      RunMode.treadmill ||
      RunMode.trail => null,
    };
  }

  /// The app writes uuids; any filename-safe token (`run-<id>.json.gz`) is
  /// accepted so test fixtures and future writers stay readable.
  static final RegExp idPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');

  static final RegExp uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
}

/// One line of the recorder's voice log: what happened ([outcome]:
/// `spoken`, `toned:stale`, `cut:step`, `unconfirmed:speaking`, `line:m=1
/// out=..`) to the line named [tag], [tMs] after Start.
class VoiceNote {
  const VoiceNote(this.tMs, this.tag, this.outcome);

  final int tMs;
  final String tag;
  final String outcome;

  List<Object?> toJson() => [tMs, tag, outcome];

  factory VoiceNote.fromJson(Object? json) {
    if (json case [final int t, final String tag, final String outcome]) {
      return VoiceNote(t, tag, outcome);
    }
    throw RunFileFormatException('voice rows are [t, tag, outcome]');
  }
}

/// Canonical JSON: fixed key order and number formatting, so a decode → encode
/// round trip is byte-identical (plan §12 import/export).
class RunFileCodec {
  const RunFileCodec._();

  static double? _treadmillIncline(Map<String, Object?> json) {
    final v = json['treadmillInclinePct'];
    if (v == null) return null;
    if (v is! num || !v.isFinite || v < 0 || v > 15) {
      throw RunFileFormatException('invalid treadmill incline');
    }
    return v.toDouble();
  }

  static double? _treadmillDistance(Map<String, Object?> json, bool onBelt) {
    final v = json['treadmillDistanceM'];
    if (v == null) return null;
    if (!onBelt || v is! num || !v.isFinite || v <= 0 || v > 500000) {
      throw RunFileFormatException('invalid treadmill distance');
    }
    return v.toDouble();
  }

  static List<TreadmillMark> _treadmillMarks(
    Map<String, Object?> json,
    bool onBelt,
  ) {
    final v = json['treadmillMarks'];
    if (v == null) return const [];
    if (!onBelt || v is! List) {
      throw RunFileFormatException('invalid treadmill marks');
    }
    final out = <TreadmillMark>[];
    for (final row in v) {
      final m = TreadmillMark.fromJson(row);
      if (out.isNotEmpty &&
          (m.distanceM <= out.last.distanceM ||
              m.activeMs < out.last.activeMs)) {
        throw RunFileFormatException('treadmill marks out of order');
      }
      out.add(m);
    }
    return List.unmodifiable(out);
  }

  static String encode(RunFile run) => jsonEncode(run.toJson());

  static RunFile decode(String text) {
    Object? parsed;
    try {
      parsed = jsonDecode(text);
    } on FormatException catch (e) {
      throw RunFileFormatException('not JSON: ${e.message}');
    }
    if (parsed is! Map<String, Object?>) {
      throw RunFileFormatException('top level must be an object');
    }
    return RunFile.fromJson(parsed);
  }
}

// Helpers shared with the sidecar codec.

int _readInt(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v is! int) throw RunFileFormatException('$key must be an int');
  return v;
}

double _readDouble(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v is! num) throw RunFileFormatException('$key must be a number');
  return v.toDouble();
}

String _readString(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v is! String) throw RunFileFormatException('$key must be a string');
  return v;
}

/// ISO 8601 with an explicit `Z` or offset: a naive timestamp would parse
/// in the phone's local zone and shift with travel.
final RegExp _isoWithOffset = RegExp(r'(Z|[+-]\d\d:?\d\d)$');

DateTime _readDateTime(Map<String, Object?> json, String key) {
  final v = _readString(json, key);
  final parsed = DateTime.tryParse(v);
  if (parsed == null || !_isoWithOffset.hasMatch(v)) {
    throw RunFileFormatException('$key must be ISO 8601 with Z or an offset');
  }
  return parsed.toUtc();
}

List<Object?> _readList(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v is! List) throw RunFileFormatException('$key must be a list');
  return v;
}

Map<String, Object?> _asMap(Object? v, String what) {
  if (v is! Map<String, Object?>) {
    throw RunFileFormatException('$what must be an object');
  }
  return v;
}

/// Metres and similar are stored with 2 dp so encode(decode(x)) is stable.
num _num(double v) {
  final r = (v * 100).round() / 100;
  return r == r.truncateToDouble() ? r.toInt() : r;
}

num? _numOrNull(double? v, int dp) {
  if (v == null) return null;
  final f = _pow10[dp];
  final r = (v * f).round() / f;
  return r == r.truncateToDouble() ? r.toInt() : r;
}

const _pow10 = [1, 10, 100, 1000, 10000, 100000, 1000000];

// Exposed for the sidecar codec in the same library group.
int readIntField(Map<String, Object?> json, String key) => _readInt(json, key);
double readDoubleField(Map<String, Object?> json, String key) =>
    _readDouble(json, key);
String readStringField(Map<String, Object?> json, String key) =>
    _readString(json, key);
DateTime readDateTimeField(Map<String, Object?> json, String key) =>
    _readDateTime(json, key);
List<Object?> readListField(Map<String, Object?> json, String key) =>
    _readList(json, key);
Map<String, Object?> asMapField(Object? v, String what) => _asMap(v, what);

/// What the runner chose at Start for a Free or goal run, every chase line the
/// recorder said under it, and every mid-run two-button prompt (core-jvm
/// `RunFile.CoachLog`). Optional key `coach`, written only when the run
/// carried a choice or a prompt. [choice] is null on a run with no Start choice
/// (an interval session). [cues] are `[kind, km, tMs]` rows (`kind`: `ahead`,
/// `behind`, `slipping`, `furthest`, `last2k`); [prompts] are the answered
/// prompts, which feed the later post-run line. `tMs` is elapsed time from
/// Start, pauses included.
class CoachLog {
  const CoachLog({this.choice, this.cues = const [], this.prompts = const []});

  /// `chase` or `steady` (see `CoachChoice`); kept as the stored name so a
  /// choice from a newer build survives a round trip.
  final String? choice;
  final List<CoachCue> cues;
  final List<CoachPromptLog> prompts;

  Map<String, Object?> toJson() => {
    if (choice != null) 'choice': choice,
    'cues': [for (final c in cues) c.toJson()],
    if (prompts.isNotEmpty) 'prompts': [for (final p in prompts) p.toJson()],
  };

  static const Set<String> _keys = {'choice', 'cues', 'prompts'};

  factory CoachLog.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw RunFileFormatException('coach must be an object');
    }
    for (final k in json.keys) {
      if (!_keys.contains(k)) {
        throw RunFileNewerVersionException('unknown coach key "$k"');
      }
    }
    final choice = json['choice'];
    if (choice != null && (choice is! String || choice.isEmpty)) {
      throw RunFileFormatException('coach.choice must be a string');
    }
    final raw = json['cues'] ?? const <Object?>[];
    if (raw is! List) {
      throw RunFileFormatException('coach.cues must be a list');
    }
    final rawPrompts = json['prompts'] ?? const <Object?>[];
    if (rawPrompts is! List) {
      throw RunFileFormatException('coach.prompts must be a list');
    }
    return CoachLog(
      choice: choice as String?,
      cues: [for (final c in raw) CoachCue.fromJson(c)],
      prompts: [for (final p in rawPrompts) CoachPromptLog.fromJson(p)],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CoachLog &&
      other.choice == choice &&
      _listEq(other.cues, cues) &&
      _listEq(other.prompts, prompts);

  @override
  int get hashCode =>
      Object.hash(choice, Object.hashAll(cues), Object.hashAll(prompts));

  static bool _listEq<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The Garmin watch that recorded a run and how it sampled the track (core-jvm
/// `RunFile.WatchInfo`). Optional key `watch`, written only for a watch run.
/// [rateChanges] are `[atMs, rateS]` steps from the run start: the first is at
/// 0, `atMs` strictly ascends, `rateS` is seconds between samples and 0 means
/// no track (splits and laps only). The run's distance, splits and laps are the
/// watch's own figures; the track is display data.
class WatchInfo {
  const WatchInfo({required this.model, required this.rateChanges});

  /// `garmin:<model>`, e.g. `garmin:forerunner265`.
  final String model;
  final List<RateChange> rateChanges;

  /// More than one step: the watch lowered the sample rate during the run.
  bool get trackThinned => rateChanges.length > 1;

  Map<String, Object?> toJson() => {
    'model': model,
    'rateChanges': [for (final r in rateChanges) r.toJson()],
  };

  static const Set<String> _keys = {'model', 'rateChanges'};

  factory WatchInfo.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw RunFileFormatException('watch must be an object');
    }
    for (final k in json.keys) {
      if (!_keys.contains(k)) {
        throw RunFileNewerVersionException('unknown watch key "$k"');
      }
    }
    final model = json['model'];
    if (model is! String || model.isEmpty) {
      throw RunFileFormatException('watch.model must be a non-empty string');
    }
    final raw = json['rateChanges'];
    if (raw is! List || raw.isEmpty) {
      throw RunFileFormatException(
        'watch.rateChanges must be a non-empty list',
      );
    }
    final changes = [for (final r in raw) RateChange.fromJson(r)];
    if (changes.first.atMs != 0) {
      throw RunFileFormatException('watch.rateChanges must start at 0');
    }
    for (var i = 1; i < changes.length; i++) {
      if (changes[i].atMs <= changes[i - 1].atMs) {
        throw RunFileFormatException('watch.rateChanges must ascend');
      }
    }
    return WatchInfo(model: model, rateChanges: changes);
  }

  @override
  bool operator ==(Object other) =>
      other is WatchInfo &&
      other.model == model &&
      CoachLog._listEq(other.rateChanges, rateChanges);

  @override
  int get hashCode => Object.hash(model, Object.hashAll(rateChanges));
}

/// One step of the watch's track sampling: from [atMs] on, a sample every
/// [rateS] seconds (0 = no track).
class RateChange {
  const RateChange(this.atMs, this.rateS);

  final int atMs;
  final int rateS;

  List<Object> toJson() => [atMs, rateS];

  factory RateChange.fromJson(Object? json) {
    if (json is! List ||
        json.length != 2 ||
        json[0] is! int ||
        json[1] is! int ||
        (json[0] as int) < 0 ||
        (json[1] as int) < 0) {
      throw RunFileFormatException(
        'watch rate change must be [atMs >= 0, rateS >= 0]',
      );
    }
    return RateChange(json[0] as int, json[1] as int);
  }

  @override
  bool operator ==(Object other) =>
      other is RateChange && other.atMs == atMs && other.rateS == rateS;

  @override
  int get hashCode => Object.hash(atMs, rateS);
}

/// One logged cue: its [kind], the whole [km] it fell on and the run time.
class CoachCue {
  const CoachCue(this.kind, this.km, this.tMs);

  final String kind;
  final int km;
  final int tMs;

  List<Object> toJson() => [kind, km, tMs];

  factory CoachCue.fromJson(Object? json) {
    if (json is! List ||
        json.length != 3 ||
        json[0] is! String ||
        json[1] is! int ||
        json[2] is! int) {
      throw RunFileFormatException('coach cue must be [kind, km, tMs]');
    }
    return CoachCue(json[0] as String, json[1] as int, json[2] as int);
  }

  @override
  bool operator ==(Object other) =>
      other is CoachCue &&
      other.kind == kind &&
      other.km == km &&
      other.tMs == tMs;

  @override
  int get hashCode => Object.hash(kind, km, tMs);
}

/// One answered mid-run prompt: what triggered it (`last2k`, `behindTarget`,
/// `aheadOfPb`, `betweenReps`), the two [options] offered (first = single
/// headset press), the [choice] (`push`, `hold` or `ease`; `hold` on a
/// timeout), its [source] (`tap`, `headset` or `timeout`), the whole [km] (or
/// rep) it fell on, and when it opened and was answered (elapsed ms).
class CoachPromptLog {
  const CoachPromptLog({
    required this.trigger,
    required this.options,
    required this.choice,
    required this.source,
    required this.km,
    required this.openedMs,
    required this.answeredMs,
  });

  final String trigger;
  final List<String> options;
  final String choice;
  final String source;
  final int km;
  final int openedMs;
  final int answeredMs;

  /// Time from the prompt opening to the answer: a short one is a decisive tap.
  int get reactionMs => answeredMs - openedMs;

  List<Object> toJson() => [
    trigger,
    options,
    choice,
    source,
    km,
    openedMs,
    answeredMs,
  ];

  factory CoachPromptLog.fromJson(Object? json) {
    if (json is! List ||
        json.length != 7 ||
        json[0] is! String ||
        json[1] is! List ||
        (json[1] as List).any((o) => o is! String) ||
        json[2] is! String ||
        json[3] is! String ||
        json[4] is! int ||
        json[5] is! int ||
        json[6] is! int) {
      throw RunFileFormatException(
        'coach prompt must be [trigger, [options], choice, source, km, '
        'openedMs, answeredMs]',
      );
    }
    return CoachPromptLog(
      trigger: json[0] as String,
      options: [for (final o in json[1] as List) o as String],
      choice: json[2] as String,
      source: json[3] as String,
      km: json[4] as int,
      openedMs: json[5] as int,
      answeredMs: json[6] as int,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CoachPromptLog &&
      other.trigger == trigger &&
      other.choice == choice &&
      other.source == source &&
      other.km == km &&
      other.openedMs == openedMs &&
      other.answeredMs == answeredMs &&
      other.options.length == options.length &&
      [for (var i = 0; i < options.length; i++) options[i] == other.options[i]]
          .every((e) => e);

  @override
  int get hashCode => Object.hash(
    trigger,
    choice,
    source,
    km,
    openedMs,
    answeredMs,
    Object.hashAll(options),
  );
}

/// One treadmill distance marker: [distanceM] was reached after [activeMs] of
/// moving time. File form `[activeMs, distanceM]`.
class TreadmillMark {
  const TreadmillMark(this.activeMs, this.distanceM);
  final int activeMs;
  final double distanceM;

  List<Object> toJson() => [activeMs, distanceM];

  factory TreadmillMark.fromJson(Object? raw) {
    if (raw is! List ||
        raw.length != 2 ||
        raw[0] is! int ||
        raw[1] is! num ||
        (raw[0] as int) < 0 ||
        !(raw[1] as num).isFinite ||
        (raw[1] as num) <= 0 ||
        (raw[1] as num) > 500000) {
      throw RunFileFormatException('invalid treadmill mark');
    }
    return TreadmillMark(raw[0] as int, (raw[1] as num).toDouble());
  }
}
