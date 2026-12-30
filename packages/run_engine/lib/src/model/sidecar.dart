import 'dart:convert';

import '../run_mode.dart';
import 'run_file.dart';
import 'trail_override.dart';
import 'verdict.dart';

enum LapEditOp { merge, split, keep, drop }

/// How a run felt, one tap after it (Easy, Right, Hard). Display and
/// companion data only: never an input to a verdict.
enum RunFeel {
  easy,
  right,
  hard;

  static RunFeel? decode(Object? v) {
    if (v is! String) return null;
    for (final f in values) {
      if (f.name == v) return f;
    }
    return null;
  }
}

/// A fix-laps edit (plan §5, §6 "Keep it, merge it, or drop it?"), indexed
/// against `RepDetection.laps` and applied in order before detection:
/// - `merge`: join lap `index` with the one after it;
/// - `split`: cut lap `index` at `atMs` (ms since run start);
/// - `keep`: accept lap `index` as its phase even outside the preset window
///   (a 3:20 last rep stays a rep; it is marked `outsideWindow`);
/// - `drop`: accept it as its phase but exclude it from every metric and
///   from the verdict, like an interrupted rep the runner chose to discard.
class LapEdit {
  const LapEdit.merge(this.index) : op = LapEditOp.merge, atMs = null;
  const LapEdit.split(this.index, int this.atMs) : op = LapEditOp.split;
  const LapEdit.keep(this.index) : op = LapEditOp.keep, atMs = null;
  const LapEdit.drop(this.index) : op = LapEditOp.drop, atMs = null;

  final LapEditOp op;
  final int index;
  final int? atMs;

  bool get isMerge => op == LapEditOp.merge;
  bool get isSplit => op == LapEditOp.split;
  bool get isKeep => op == LapEditOp.keep;
  bool get isDrop => op == LapEditOp.drop;

  Map<String, Object?> toJson() => {
    'op': op.name,
    'index': index,
    if (isSplit) 'at': atMs,
  };

  factory LapEdit.fromJson(Map<String, Object?> json) {
    final op = readStringField(json, 'op');
    final index = readIntField(json, 'index');
    if (index < 0) throw RunFileFormatException('lap_edit.index < 0');
    switch (op) {
      case 'merge':
        return LapEdit.merge(index);
      case 'split':
        return LapEdit.split(index, readIntField(json, 'at'));
      case 'keep':
        return LapEdit.keep(index);
      case 'drop':
        return LapEdit.drop(index);
      default:
        throw RunFileFormatException(
          'lap_edit.op must be merge|split|keep|drop',
        );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LapEdit &&
      other.op == op &&
      other.index == index &&
      other.atMs == atMs;

  @override
  int get hashCode => Object.hash(op, index, atMs);
}

/// `run-<uuid>.edits.json` (plan §4): every user-authored or frozen fact
/// about a run, so a rebuild reproduces history instead of recomputing it.
///
/// Schema history (§18.7):
/// - 1: lap edits, override (`fourByFour|free`, `free` meaning today's
///   [RunMode.laps]), notes, frozen verdict, history.
/// - 2: adds optional `weather` and `cooper` objects (Phase 3 fills them;
///   this build carries them opaquely so a rewrite never drops them).
///   Missing keys read as absent; a v1 sidecar is re-encoded as v2.
/// - 3 (Phase 3 §3.8): `run_type_override` uses the schema-3 vocabulary
///   (`fourByFour` → `intervals`, mapped on read); adds `comparison_key`, a
///   cache of the run's comparison key for the index (never an input).
///   K1 adds an optional `parkrun` object (course id, official time); an
///   older schema-3 reader ignores it.
class RunSidecar {
  const RunSidecar({
    required this.runId,
    this.lapEdits = const [],
    this.runTypeOverride,
    this.notes,
    this.frozenVerdict,
    this.verdictHistory = const [],
    this.weather,
    this.cooper,
    this.comparisonKey,
    this.parkrun,
    this.place,
    this.street,
    this.streetTried = false,
    this.title,
    this.utcOffsetMin,
    this.zoneId,
    this.placeTries = 0,
    this.sends = const {},
    this.feel,
    this.trailOverride,
    this.goalTarget,
    this.readSchema = schema,
  });

  static const int schema = 3;
  static const int minReadSchema = 1;

  /// The schema the decoded bytes carried; not serialised.
  final int readSchema;

  final String runId;
  final List<LapEdit> lapEdits;

  /// Any of the run types (§18.2); a 4x4 override on a Laps file runs the
  /// by-feel detector.
  final RunMode? runTypeOverride;

  /// Reserved (§18.5, §18.4): opaque JSON objects owned by Phase 3. Kept
  /// byte-for-byte through decode → encode.
  final Map<String, Object?>? weather;
  final Map<String, Object?>? cooper;
  final String? notes;
  final Verdict? frozenVerdict;

  /// Cache only (the index groups by it); the engine derives the key from
  /// the run file and override, never from here.
  final String? comparisonKey;

  /// K1: the course and the runner's official time. An input: both feed
  /// the verdict (key and headline), so changing either unfreezes it.
  final ParkrunInfo? parkrun;

  /// Where the run started, as the phone's geocoder named it ("Albert
  /// Park"). Display only, never an input. Absent until resolved, and when
  /// there is no fix or no geocoder.
  final String? place;

  /// The start's street name (no house number); null until looked up, or
  /// when the geocoder has none.
  final String? street;

  /// A street lookup has been answered for this run (with or without a
  /// street), so an older run with an area but no street is asked once, not
  /// every time its detail opens.
  final bool streetTried;

  /// The runner's own call on which trail this run is on (null = automatic).
  /// Read by trail grouping, so it decides which runs a trail verdict compares
  /// against; it never changes how a run is scored.
  final TrailOverride? trailOverride;

  /// A goal run's target as it was raced: what Start showed, and the time the
  /// run was re-aimed to by an ease off, if it was. Companion data only; never
  /// an input to a verdict.
  final GoalTargetRecord? goalTarget;

  /// The runner's own name for the run; replaces the automatic title.
  /// Display only, so it survives every recalculation.
  final String? title;

  /// The UTC offset in minutes where and when the run STARTED: buckets the
  /// time of day in the zone the runner was in. With [zoneId] set it was
  /// worked out from the start fix (DST-correct at the start instant);
  /// without, it is the phone's offset stamped at finish (an indoor run).
  /// Absent on older runs until they are backfilled.
  final int? utcOffsetMin;

  /// The IANA zone the run started in ("Asia/Singapore"), from the start
  /// fix or the run file's own `tz`. Absent for a run with neither.
  final String? zoneId;

  /// Place lookups that found no name (geocoder absent, offline, failed).
  /// The app stops asking after three.
  final int placeTries;

  /// Send runs: what happened the last time this run went to each target
  /// ([SendRecord], by target id). Never an input to a verdict; it only
  /// decides whether an automatic send is still due.
  final Map<String, SendRecord> sends;

  /// The runner's feel tap for this run; null until tapped. Display and
  /// companion data only.
  final RunFeel? feel;

  /// The [sends] key marking that the feel reached the companion server.
  static const String feelSendId = 'companion_feel';

  /// Set (or clear) the feel. A changed feel is unsent again: the
  /// [feelSendId] log entry is dropped so the companion gets the new one.
  RunSidecar withFeel(RunFeel? next) => next == feel
      ? this
      : copyWith(
          feel: next,
          sends: {
            for (final e in sends.entries)
              if (e.key != feelSendId) e.key: e.value,
          },
        );

  /// True while an AUTOMATIC send to [targetId] is still due: never tried,
  /// or failed fewer than [SendRecord.maxAutoTries] times. A run that went
  /// through once is never sent again automatically.
  bool autoSendDue(String targetId) {
    final r = sends[targetId];
    return r == null || (!r.ok && r.tries < SendRecord.maxAutoTries);
  }

  /// Record one attempt to [targetId] at [at]. A success clears the failure
  /// count; a failure adds one and keeps [error] (short, user-readable).
  ///
  /// [auto] marks an automatic attempt. Only those count towards
  /// [SendRecord.maxAutoTries]: a failed manual (Send button) attempt never
  /// burns automatic retries, and never un-sends a run that already went.
  RunSidecar withSend(
    String targetId, {
    required bool ok,
    required DateTime at,
    String? error,
    bool auto = true,
  }) {
    final prev = sends[targetId];
    final SendRecord next;
    if (ok) {
      next = SendRecord(ok: true, at: at.toUtc());
    } else if (auto) {
      next = SendRecord(
        ok: false,
        at: at.toUtc(),
        tries: prev == null || prev.ok ? 1 : prev.tries + 1,
        error: error,
      );
    } else if (prev == null || !prev.ok) {
      next = SendRecord(
        ok: false,
        at: at.toUtc(),
        tries: prev?.tries ?? 0,
        error: error,
      );
    } else {
      return this;
    }
    return copyWith(sends: {...sends, targetId: next});
  }

  /// Earlier verdicts, oldest first: every verdict that was unfrozen by a
  /// fix-laps edit or override, or replaced by an engine bump (plan §5
  /// "previous text kept in verdict history"), so a rebuild from sidecars
  /// keeps the history the DB `verdict` table shows.
  final List<Verdict> verdictHistory;

  bool get isEmpty =>
      lapEdits.isEmpty &&
      runTypeOverride == null &&
      notes == null &&
      frozenVerdict == null &&
      verdictHistory.isEmpty &&
      weather == null &&
      cooper == null &&
      comparisonKey == null &&
      place == null &&
      street == null &&
      !streetTried &&
      title == null &&
      utcOffsetMin == null &&
      zoneId == null &&
      placeTries == 0 &&
      sends.isEmpty &&
      feel == null &&
      trailOverride == null &&
      goalTarget == null &&
      parkrun == null;

  RunSidecar copyWith({
    List<LapEdit>? lapEdits,
    Object? runTypeOverride = _unset,
    Object? notes = _unset,
    Object? frozenVerdict = _unset,
    List<Verdict>? verdictHistory,
    Object? weather = _unset,
    Object? cooper = _unset,
    Object? comparisonKey = _unset,
    Object? parkrun = _unset,
    Object? place = _unset,
    Object? street = _unset,
    bool? streetTried,
    Object? title = _unset,
    Object? utcOffsetMin = _unset,
    Object? zoneId = _unset,
    int? placeTries,
    Map<String, SendRecord>? sends,
    Object? feel = _unset,
    Object? trailOverride = _unset,
    Object? goalTarget = _unset,
  }) => RunSidecar(
    runId: runId,
    goalTarget: identical(goalTarget, _unset)
        ? this.goalTarget
        : goalTarget as GoalTargetRecord?,
    sends: sends ?? this.sends,
    feel: identical(feel, _unset) ? this.feel : feel as RunFeel?,
    trailOverride: identical(trailOverride, _unset)
        ? this.trailOverride
        : trailOverride as TrailOverride?,
    place: identical(place, _unset) ? this.place : place as String?,
    street: identical(street, _unset) ? this.street : street as String?,
    streetTried: streetTried ?? this.streetTried,
    title: identical(title, _unset) ? this.title : title as String?,
    utcOffsetMin: identical(utcOffsetMin, _unset)
        ? this.utcOffsetMin
        : utcOffsetMin as int?,
    zoneId: identical(zoneId, _unset) ? this.zoneId : zoneId as String?,
    placeTries: placeTries ?? this.placeTries,
    parkrun: identical(parkrun, _unset)
        ? this.parkrun
        : parkrun as ParkrunInfo?,
    comparisonKey: identical(comparisonKey, _unset)
        ? this.comparisonKey
        : comparisonKey as String?,
    weather: identical(weather, _unset)
        ? this.weather
        : weather as Map<String, Object?>?,
    cooper: identical(cooper, _unset)
        ? this.cooper
        : cooper as Map<String, Object?>?,
    verdictHistory: verdictHistory ?? this.verdictHistory,
    lapEdits: lapEdits ?? this.lapEdits,
    runTypeOverride: identical(runTypeOverride, _unset)
        ? this.runTypeOverride
        : runTypeOverride as RunMode?,
    notes: identical(notes, _unset) ? this.notes : notes as String?,
    frozenVerdict: identical(frozenVerdict, _unset)
        ? this.frozenVerdict
        : frozenVerdict as Verdict?,
  );

  /// Fix-laps: append an edit and drop the frozen verdict so the next
  /// analysis recomputes (plan §5: recompute only on fix-laps, override, or
  /// an engine bump). The old verdict text is the store's history to keep.
  RunSidecar withLapEdit(LapEdit edit) =>
      _unfrozen().copyWith(lapEdits: [...lapEdits, edit]);

  /// Override the run type; also unfreezes the verdict.
  RunSidecar withOverride(RunMode? mode) =>
      _unfrozen().copyWith(runTypeOverride: mode);

  /// What the verdict was computed from ([Verdict.inputsKey]): edits,
  /// override and (K1, only when set) the parkrun course and official time.
  String get inputsKey => Verdict.inputsKeyFor(
    lapEdits,
    runTypeOverride,
    parkrun: parkrun?.toJson(),
  );

  /// Set the course or the official time (K1); unfreezes the verdict, which
  /// moves to history, like an override.
  RunSidecar withParkrun(ParkrunInfo? info) =>
      _unfrozen().copyWith(parkrun: info == null || info.isEmpty ? null : info);

  /// Freeze [verdict]; a different verdict already frozen moves to history
  /// (an engine bump recomputed it). An engine bump that leaves the headline
  /// and text unchanged adds no history line (Phase 3 eng-review INFO).
  RunSidecar withFrozenVerdict(Verdict verdict) {
    final current = frozenVerdict;
    final replaced =
        current != null &&
        current.engineVersion != verdict.engineVersion &&
        !current.sameText(verdict);
    return copyWith(
      frozenVerdict: verdict,
      verdictHistory: replaced ? [...verdictHistory, current] : verdictHistory,
    );
  }

  RunSidecar _unfrozen() => frozenVerdict == null
      ? this
      : copyWith(
          frozenVerdict: null,
          verdictHistory: [...verdictHistory, frozenVerdict!],
        );

  Map<String, Object?> toJson() => {
    'schema': schema,
    'run_id': runId,
    'lap_edits': lapEdits.map((e) => e.toJson()).toList(),
    'run_type_override': runTypeOverride?.name,
    'notes': notes,
    'frozen_verdict': frozenVerdict?.toJson(),
    'verdict_history': verdictHistory.map((v) => v.toJson()).toList(),
    'weather': weather,
    'cooper': cooper,
    'comparison_key': comparisonKey,
    _parkrunKey: ?parkrun?.toJson(),
    'place': ?place,
    'street': ?street,
    if (streetTried) 'street_tried': true,
    'title': ?title,
    'utc_offset_min': ?utcOffsetMin,
    'zone_id': ?zoneId,
    if (placeTries > 0) 'place_tries': placeTries,
    if (sends.isNotEmpty)
      'sends': {for (final e in sends.entries) e.key: e.value.toJson()},
    'feel': ?feel?.name,
    'trail_override': ?trailOverride?.toJson(),
    'goal_target': ?goalTarget?.toJson(),
  };

  /// Newer than this build (W6): the app must treat the run as read-only and
  /// never rewrite the sidecar, rather than call it damaged.
  factory RunSidecar.fromJson(Map<String, Object?> json) {
    final schemaValue = json['schema'];
    if (schemaValue is int && schemaValue > schema) {
      throw RunFileNewerVersionException(
        'sidecar schema $schemaValue is newer than $schema',
      );
    }
    if (schemaValue is! int || schemaValue < minReadSchema) {
      throw RunFileFormatException(
        'sidecar schema must be $minReadSchema..$schema',
      );
    }
    final runId = readStringField(json, 'run_id');
    if (!RunFile.idPattern.hasMatch(runId)) {
      throw RunFileFormatException('sidecar run_id must be a uuid');
    }
    final overrideName = json['run_type_override'];
    if (overrideName != null && overrideName is! String) {
      throw RunFileFormatException('run_type_override must be a string');
    }
    final override = overrideName == null
        ? null
        : RunMode.decode(overrideName as String, schema: schemaValue);
    Map<String, Object?>? optObject(String key) {
      final v = json[key];
      if (v == null) return null;
      if (v is! Map<String, Object?>) {
        throw RunFileFormatException('$key must be an object or null');
      }
      return v;
    }

    final notes = json['notes'];
    if (notes != null && notes is! String) {
      throw RunFileFormatException('notes must be a string or null');
    }
    final key = json['comparison_key'];
    if (key != null && key is! String) {
      throw RunFileFormatException('comparison_key must be a string or null');
    }
    String? optString(String key) {
      final v = json[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    final frozen = json['frozen_verdict'];
    final history = json['verdict_history'] ?? const [];
    if (history is! List) {
      throw RunFileFormatException('verdict_history must be a list');
    }
    return RunSidecar(
      runId: runId,
      lapEdits: readListField(
        json,
        'lap_edits',
      ).map((e) => LapEdit.fromJson(asMapField(e, 'lap_edit'))).toList(),
      runTypeOverride: override,
      notes: notes as String?,
      frozenVerdict: frozen == null
          ? null
          : Verdict.fromJson(asMapField(frozen, 'frozen_verdict')),
      verdictHistory: history
          .map((v) => Verdict.fromJson(asMapField(v, 'verdict_history')))
          .toList(),
      weather: optObject('weather'),
      cooper: optObject('cooper'),
      comparisonKey: key as String?,
      parkrun: ParkrunInfo.fromJson(optObject(_parkrunKey)),
      place: optString('place'),
      street: optString('street'),
      streetTried: json['street_tried'] == true,
      title: optString('title'),
      utcOffsetMin: json['utc_offset_min'] is int
          ? json['utc_offset_min'] as int
          : null,
      zoneId: optString('zone_id'),
      placeTries: json['place_tries'] is int ? json['place_tries'] as int : 0,
      sends: _readSends(json['sends']),
      feel: RunFeel.decode(json['feel']),
      trailOverride: TrailOverride.fromJson(json['trail_override']),
      goalTarget: GoalTargetRecord.fromJson(json['goal_target']),
      readSchema: schemaValue,
    );
  }
}

/// The target a goal run raced, kept with the run so the companion upload
/// sends the number the runner saw, not a rebuild of it. [targetMs] and
/// [source] are Start's; [eased] is set when the runner chose ease off on the
/// run: they let the goal go on purpose, so nothing judges the finish against
/// [targetMs]. [retargetMs] is retired (the 27-Oct re-aim, replaced by the
/// ease mode): read from older sidecars and uploaded as `goal_retarget_s` so an
/// older run's debrief keeps its time, never set by a current build. Lenient
/// on read.
class GoalTargetRecord {
  const GoalTargetRecord({
    required this.targetMs,
    this.source,
    this.retargetMs,
    this.eased = false,
  });

  final int targetMs;

  /// "5K on 26 Oct": the effort the target was read from.
  final String? source;

  /// The re-aimed goal time, ms (retired, see above); null if never re-aimed.
  final int? retargetMs;

  /// The runner chose ease off on this goal run: the finish is never judged
  /// against [targetMs].
  final bool eased;

  GoalTargetRecord withRetarget(int? ms) => GoalTargetRecord(
    targetMs: targetMs,
    source: source,
    retargetMs: ms ?? retargetMs,
    eased: eased,
  );

  /// This record once an ease off was chosen (it never clears).
  GoalTargetRecord withEased() => GoalTargetRecord(
    targetMs: targetMs,
    source: source,
    retargetMs: retargetMs,
    eased: true,
  );

  Map<String, Object?> toJson() => {
    'target_ms': targetMs,
    'source': ?source,
    'retarget_ms': ?retargetMs,
    if (eased) 'eased': true,
  };

  static GoalTargetRecord? fromJson(Object? j) {
    if (j is! Map<String, Object?>) return null;
    final t = j['target_ms'];
    if (t is! int || t <= 0) return null;
    final s = j['source'];
    final r = j['retarget_ms'];
    return GoalTargetRecord(
      targetMs: t,
      source: s is String && s.isNotEmpty ? s : null,
      retargetMs: r is int && r > 0 ? r : null,
      eased: j['eased'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GoalTargetRecord &&
      other.targetMs == targetMs &&
      other.source == source &&
      other.retargetMs == retargetMs &&
      other.eased == eased;

  @override
  int get hashCode => Object.hash(targetMs, source, retargetMs, eased);
}

/// One run's last send to one target (Send runs). Lenient on read: a
/// malformed entry is dropped, never a reason to call the sidecar damaged.
class SendRecord {
  const SendRecord({
    required this.ok,
    required this.at,
    this.tries = 0,
    this.error,
  });

  /// Automatic attempts stop after this many failures in a row.
  static const int maxAutoTries = 3;

  final bool ok;
  final DateTime at;

  /// Failed attempts since the last success.
  final int tries;
  final String? error;

  Map<String, Object?> toJson() => {
    'ok': ok,
    'at': at.toUtc().toIso8601String(),
    if (tries > 0) 'tries': tries,
    'error': ?error,
  };

  static SendRecord? fromJson(Object? j) {
    if (j is! Map<String, Object?>) return null;
    final ok = j['ok'];
    final at = j['at'];
    final when = at is String ? DateTime.tryParse(at) : null;
    if (ok is! bool || when == null) return null;
    final tries = j['tries'];
    final error = j['error'];
    return SendRecord(
      ok: ok,
      at: when.toUtc(),
      tries: tries is int && tries > 0 ? tries : 0,
      error: error is String && error.isNotEmpty ? error : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SendRecord &&
      other.ok == ok &&
      other.at == at &&
      other.tries == tries &&
      other.error == error;

  @override
  int get hashCode => Object.hash(ok, at, tries, error);
}

Map<String, SendRecord> _readSends(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, SendRecord>{};
  for (final e in raw.entries) {
    final r = SendRecord.fromJson(e.value);
    if (e.key is String && r != null) out[e.key as String] = r;
  }
  return out;
}

/// A parkrun's course and official time (K1), both optional.
class ParkrunInfo {
  const ParkrunInfo({
    this.courseId,
    this.officialTimeSeconds,
    this.eventTagged = false,
  });

  /// The runner tagged a finished run as the event after the fact (a run
  /// not started as the event session). It ranks on the 5K board like an
  /// event run; the verdict, laps and course boards are untouched.
  final bool eventTagged;

  /// Auto-tagged by start point (ParkrunCourses) or picked by the runner.
  final String? courseId;

  /// The runner's official time, whole seconds; replaces the GPS finish.
  final int? officialTimeSeconds;

  bool get isEmpty =>
      courseId == null && officialTimeSeconds == null && !eventTagged;

  /// An official time more than this far from the GPS finish is taken as a
  /// typo (2:43 for 24:03): the entry UI refuses it and the engine ignores
  /// it, so it can never become a PB.
  static const double maxOfficialDeviation = 0.20;

  /// A 5 km finish outside 12:00 to 1:30:00 is not a real time.
  static const int minOfficialSeconds = 12 * 60;
  static const int maxOfficialSeconds = 90 * 60;

  /// True when [officialSeconds] is a real 5 km time (12:00 to 1:30:00)
  /// and within ±[maxOfficialDeviation] of the GPS finish ([gpsSeconds]).
  static bool plausibleOfficial(int officialSeconds, double gpsSeconds) =>
      officialTimeProblem(officialSeconds, gpsSeconds: gpsSeconds) == null;

  /// Why the entry screen refuses [officialSeconds], or null when it is
  /// fine. Same rule the engine applies, so the UI and a written sidecar
  /// never disagree.
  static String? officialTimeProblem(
    int officialSeconds, {
    double? gpsSeconds,
    double? movingSeconds,
  }) {
    if (officialSeconds < minOfficialSeconds ||
        officialSeconds > maxOfficialSeconds) {
      return 'That time looks off. Enter it as mm:ss, between 12:00 and '
          '1:30:00.';
    }
    if (gpsSeconds != null &&
        gpsSeconds > 0 &&
        (officialSeconds - gpsSeconds).abs() >
            maxOfficialDeviation * gpsSeconds) {
      return "That's a long way from your GPS time. Check it and try again.";
    }
    // With no GPS 5K, only a time far too fast is refused: the clock can run
    // on past the finish, so a slower or somewhat faster one stands.
    if (movingSeconds != null &&
        officialSeconds < (1 - maxOfficialDeviation) * movingSeconds) {
      return "That's much faster than your watch shows. Check it and try "
          'again.';
    }
    return null;
  }

  ParkrunInfo copyWith({
    Object? courseId = _unset,
    Object? officialTimeSeconds = _unset,
    bool? eventTagged,
  }) => ParkrunInfo(
    eventTagged: eventTagged ?? this.eventTagged,
    courseId: identical(courseId, _unset) ? this.courseId : courseId as String?,
    officialTimeSeconds: identical(officialTimeSeconds, _unset)
        ? this.officialTimeSeconds
        : officialTimeSeconds as int?,
  );

  Map<String, Object?> toJson() => {
    'course_id': ?courseId,
    'official_time_s': ?officialTimeSeconds,
    if (eventTagged) 'event_tagged': true,
  };

  static ParkrunInfo? fromJson(Map<String, Object?>? j) {
    if (j == null) return null;
    final course = j['course_id'];
    final official = j['official_time_s'];
    if (course != null && (course is! String || course.isEmpty)) {
      throw RunFileFormatException('course_id must be a string');
    }
    if (official != null && (official is! int || official <= 0)) {
      throw RunFileFormatException('official_time_s must be a positive int');
    }
    final tagged = j['event_tagged'];
    if (tagged != null && tagged is! bool) {
      throw RunFileFormatException('event_tagged must be a bool');
    }
    final info = ParkrunInfo(
      courseId: course as String?,
      officialTimeSeconds: official as int?,
      eventTagged: tagged == true,
    );
    return info.isEmpty ? null : info;
  }

  @override
  bool operator ==(Object other) =>
      other is ParkrunInfo &&
      other.courseId == courseId &&
      other.officialTimeSeconds == officialTimeSeconds &&
      other.eventTagged == eventTagged;

  @override
  int get hashCode => Object.hash(courseId, officialTimeSeconds, eventTagged);
}

const _unset = Object();

const _parkrunKey = 'parkrun'; // event-name-ok: data key

class RunSidecarCodec {
  const RunSidecarCodec._();

  static String encode(RunSidecar sidecar) => jsonEncode(sidecar.toJson());

  static RunSidecar decode(String text) {
    Object? parsed;
    try {
      parsed = jsonDecode(text);
    } on FormatException catch (e) {
      throw RunFileFormatException('sidecar not JSON: ${e.message}');
    }
    if (parsed is! Map<String, Object?>) {
      throw RunFileFormatException('sidecar top level must be an object');
    }
    return RunSidecar.fromJson(parsed);
  }
}
