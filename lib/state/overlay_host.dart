/// Run's side of the fitness overlay: the daily check-in, the week strip and
/// Health Age, all held on the runner's own companion server and shown by the
/// shared `supreme_overlay` package.
///
/// This file is the glue only: an HTTP adapter over the existing
/// [CompanionHttp], the Settings switch, and the sends that feed the server
/// (the week plan and the VO2 estimate). Nothing here holds a token apart
/// from asking the companion for it, and a 401 goes to the companion's
/// existing unauthorised handling.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:supreme_overlay/supreme_overlay.dart';

import 'coach_week.dart';
import 'companion.dart';
import 'overlay_flags.dart';
import 'settings.dart';
import 'training_week.dart';

/// [OverlayTransport] over the companion's own HTTP seam: the same base
/// address, timeouts and test fakes as every other companion call.
class CompanionOverlayTransport implements OverlayTransport {
  CompanionOverlayTransport(this.client, {this.onOverlay});
  final CompanionClient client;

  /// The whole `GET /v1/overlay` reply, for what the shared package does not
  /// read: the coach's week. Null when the server says the overlay is off. It
  /// is taken out of what the package gets, which keeps replies on disk.
  final void Function(Object? reply)? onOverlay;

  int _asked = 0;
  int _seen = 0;

  /// Reads still out began before a change made here: too old to show.
  void dropEarlier() => _seen = _asked;

  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    final segments = [
      ...client.base.pathSegments.where((s) => s.isNotEmpty),
      ...request.path.split('/').where((s) => s.isNotEmpty),
    ];
    final read = request.method == 'GET' && request.path.endsWith('/overlay');
    final n = read ? ++_asked : 0;
    try {
      final r = await client.http.send(
        CompanionRequest(
          method: request.method,
          uri: client.base.replace(pathSegments: segments),
          headers: request.headers,
          body: request.body == null ? null : utf8.encode(request.body!),
        ),
      );
      final reply = OverlayReply(r.status, r.body);
      if (!read || (!reply.ok && r.status != 404)) return reply;
      final j = reply.ok ? reply.json : null;
      if (n > _seen) {
        _seen = n;
        onOverlay?.call(j);
      }
      if (j is! Map || !j.containsKey('coach_week')) return reply;
      return OverlayReply(r.status, jsonEncode({...j}..remove('coach_week')));
    } on CompanionNetworkError {
      throw const OverlayNetworkError();
    }
  }
}

List<CoachDay> _coachChangesOf(Object? reply) => coachChanges(reply);

class OverlayHost extends ChangeNotifier {
  OverlayHost({
    required this.companion,
    required Directory dataDir,
    DateTime Function()? now,
    AppSettings Function()? settingsOf,
    OverlayController? overlay,
    OverlayStateStore? stateStore,
  }) : _now = now ?? DateTime.now,
       _settings = settingsOf {
    _transport = CompanionOverlayTransport(
      companion.client,
      onOverlay: _readCoachWeek,
    );
    this.overlay =
        overlay ??
        OverlayController(
          client: OverlayClient(
            transport: _transport,
            token: companion.token,
            onUnauthorized: companion.handleUnauthorized,
          ),
          dataDir: dataDir,
          store: stateStore,
          now: now,
        );
    companion.addListener(_onCompanion);
  }

  final CompanionController companion;
  late final OverlayController overlay;
  late final CompanionOverlayTransport _transport;
  final DateTime Function() _now;
  final AppSettings Function()? _settings;

  /// "Daily check-in & Health Age" is ON when this holds '1'.
  static const String switchName = 'companion_overlay';

  /// "Health Age uses my birth year and sex" is ON when this holds '1'. Only
  /// read while [kOverlaySendsAgeSex] is true.
  static const String ageSexName = 'companion_overlay_agesex';

  /// What the last successful plan / vo2 / profile send carried, so a send
  /// happens when it changed (the plan also once a day).
  static const String planSentName = 'companion_overlay_plan_sent';
  static const String vo2SentName = 'companion_overlay_vo2_sent';
  static const String profileSentName = 'companion_overlay_profile_sent';

  /// Set when Health Age went off (or its data went missing) and the nulls
  /// have not yet reached the server; kept until a PUT returns ok.
  static const String profileNullPendingName =
      'companion_overlay_profile_null_pending';

  List<CoachDay> _changes = const [];

  /// Runs the coach moved or eased for another sport, still to come. Empty
  /// until this start's first reply.
  List<CoachDay> get coachChanges => on ? _changes : const [];

  void _readCoachWeek(Object? reply) {
    // A reply that lands after the switch went off must not come back.
    final next = _switch || _turningOn
        ? _coachChangesOf(reply)
        : const <CoachDay>[];
    if (next.isEmpty && _changes.isEmpty) return;
    _changes = next;
    notifyListeners();
  }

  TrainingWeek? _week;
  int _weekAsked = 0;
  DateTime? _weekRead;
  bool _weekMissed = false;

  /// When the week on screen was read, once a later read has failed.
  DateTime? get trainingWeekAsOf => _weekMissed ? _weekRead : null;

  void _missedWeek(int n) {
    if (n != _weekAsked || _week == null || _weekMissed) return;
    _weekMissed = true;
    notifyListeners();
  }

  /// This week with every sport in it; null when the server has none (off, or
  /// an older one), before the first reply, and for a week that is over.
  TrainingWeek? get trainingWeek {
    final w = _week;
    if (!on || w == null) return null;
    final today = engine.dateOnly(_now());
    return w.monday == engine.addDays(today, 1 - today.weekday) ? w : null;
  }

  /// Never on disk, and never through the shared package. Offline or a server
  /// fault keeps what is on screen; a 404 is the server's "no".
  Future<void> _readTrainingWeek() async {
    final t = await companion.token();
    if (t == null || !on) return;
    final n = ++_weekAsked;
    final OverlayReply r;
    try {
      r = await _transport.send(
        OverlayRequest(
          method: 'GET',
          path: '/v1/overlay/training-week',
          headers: {'Accept': 'application/json', 'Authorization': 'Bearer $t'},
        ),
      );
    } on OverlayNetworkError {
      return _missedWeek(n);
    }
    // A newer read, or the switch went off meanwhile.
    if (n != _weekAsked || !on) return;
    if (r.status == 401) return companion.handleUnauthorized();
    if (!r.ok && r.status != 404) return _missedWeek(n);
    _weekRead = _now();
    _weekMissed = false;
    final next = r.ok ? TrainingWeek.fromJson(r.json) : null;
    if (next == null && _week == null) return;
    _week = next;
    notifyListeners();
  }

  /// Puts the hard or long run of [day]'s week back on its own day.
  Future<CoachUndo> undoCoach(CoachDay day, String type) async {
    final t = await companion.token();
    if (t == null || !on) return CoachUndo.failed;
    final OverlayReply r;
    try {
      r = await overlay.client.transport.send(
        OverlayRequest(
          method: 'POST',
          path: '/v1/overlay/coach-week/undo',
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $t',
          },
          body: jsonEncode({'monday': dayKey(day.monday), 'type': type}),
        ),
      );
    } on OverlayNetworkError {
      return CoachUndo.failed;
    }
    if (r.status == 401) await companion.handleUnauthorized();
    final j = r.ok ? r.json : null;
    if (j is! Map) return CoachUndo.failed;
    // Either way what is on screen is not true any more.
    _transport.dropEarlier();
    await overlay.refresh();
    await companion.refreshNext(now: true);
    await _readTrainingWeek();
    return j['status'] == 'applied' ? CoachUndo.done : CoachUndo.over;
  }

  bool _switch = false;

  /// Its first reply comes before the switch counts as on.
  bool _turningOn = false;
  bool _ageSex = false;
  bool _loaded = false;
  bool _busy = false;
  bool _wasEnrolled = false;
  DateTime? _lastHome;
  static const Duration _homeEvery = Duration(minutes: 1);
  String? problem;

  /// The server offers the overlay to this runner.
  bool get available => companion.overlayOffered;

  /// Available and the runner switched it on.
  bool get on => available && _switch;

  bool get ageSexOn => kOverlaySendsAgeSex && _ageSex;
  bool get busy => _busy;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      _switch = await companion.store.read(switchName) == '1';
      _ageSex = await companion.store.read(ageSexName) == '1';
    } catch (e) {
      companionLog('could not read the overlay switch (${e.runtimeType})');
    }
    _wasEnrolled = companion.enrolled;
    _apply();
    notifyListeners();
  }

  void _apply() {
    if (!on) {
      _changes = const [];
      _week = null;
      _weekAsked++;
    }
    overlay.enabled = on;
  }

  void _onCompanion() {
    if (companion.enrolled) _wasEnrolled = true;
    // Only on a real transition from linked to not linked (unlinked, or the
    // token was wiped), never on the not-yet-loaded state at start-up.
    // Switched off too: what was sent is still written down then.
    if (_wasEnrolled && !companion.enrolled) {
      _wasEnrolled = false;
      // Unlinked or token wiped: forget this runner's overlay locally. The
      // server side goes with the companion's own delete.
      _switch = false;
      _ageSex = false;
      problem = null;
      _forgetLocal();
    }
    _apply();
    notifyListeners();
  }

  /// Moves on when it is switched off, deleted or unlinked: a send still out
  /// then must not write its record, or a new local file, afterwards.
  int _epoch = 0;

  /// What the server was sent and "Health Age uses my birth year and sex" stay
  /// on the phone while the server keeps its rows ([serverKeeps]): without them
  /// the next switch-on would clear the VO2 the server holds and show that
  /// switch off.
  Future<void> _forgetLocal({bool serverKeeps = false}) async {
    _epoch++;
    for (final n in [
      switchName,
      if (!serverKeeps) ...[
        ageSexName,
        planSentName,
        vo2SentName,
        profileSentName,
        profileNullPendingName,
      ],
    ]) {
      try {
        await companion.store.delete(n);
      } catch (e) {
        companionLog('could not clear the overlay state (${e.runtimeType})');
      }
    }
    await overlay.clearLocal();
  }

  /// Settings: switch on. `PUT /v1/overlay`, then the first fetch.
  Future<bool> setOn(bool value) async {
    if (_busy) return false;
    _busy = true;
    problem = null;
    notifyListeners();
    try {
      if (value) {
        _turningOn = true;
        final o = await overlay.turnOn();
        if (o != OverlayOutcome.ok) {
          problem = o == OverlayOutcome.off
              ? 'Your server does not have this switched on for you.'
              : 'Could not turn it on. Try again.';
          return false;
        }
        _switch = true;
        await companion.store.write(switchName, '1');
        _apply();
        await _readTrainingWeek();
        return true;
      }
      if (await _nullUnsent()) {
        // The runner took these back: the server must not keep them.
        await syncProfile();
        if (await _nullUnsent() && !overlay.serverOff) {
          if (!companion.enrolled) return false; // unlinked meanwhile
          problem =
              'Still on: your birth year and sex are not off your server yet. '
              'Try again.';
          return false;
        }
      }
      _epoch++;
      final o = await overlay.turnOff();
      if (o != OverlayOutcome.ok) {
        if (!companion.enrolled) return false; // unlinked meanwhile
        problem = overlay.hasPending && !overlay.serverOff
            ? 'Still on: an answer has not reached your server yet. Try again.'
            : 'Could not switch it off. Try again.';
        return false;
      }
      _switch = false;
      companion.sportsWentOff();
      await _forgetLocal(serverKeeps: true);
      _apply();
      return true;
    } finally {
      _turningOn = false;
      _busy = false;
      notifyListeners();
    }
  }

  /// Settings: "Delete my health data". `DELETE /v1/overlay/data`; it is
  /// switched off with it, or the next visit to Home would send some again.
  Future<bool> deleteData() async {
    if (_busy) return false;
    _busy = true;
    problem = null;
    notifyListeners();
    try {
      _epoch++;
      final o = await overlay.deleteData();
      if (o != OverlayOutcome.ok) {
        if (!companion.enrolled) return false; // unlinked meanwhile
        problem = 'Could not delete your health data. Try again.';
        return false;
      }
      _switch = false;
      _ageSex = false;
      companion.sportsWentOff();
      await _forgetLocal();
      _apply();
      return true;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Settings sub-switch; reachable only while [kOverlaySendsAgeSex].
  Future<void> setAgeSex(bool value) async {
    if (!kOverlaySendsAgeSex || !on || _busy) return;
    _busy = true;
    problem = null;
    try {
      _ageSex = value;
      await companion.store.write(ageSexName, value ? '1' : '0');
      if (value) {
        // The first send always happens.
        await companion.store.delete(profileSentName);
        await companion.store.delete(profileNullPendingName);
      } else {
        // Off: the nulls go out until the server has said ok.
        await companion.store.write(profileNullPendingName, '1');
      }
      notifyListeners();
      await syncProfile();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------- Home sync

  /// Home opened or came back to the front: sends what is queued, fetches,
  /// then feeds the server the plan and VO2.
  Future<void> onHome({
    engine.BlockView? plan,
    engine.FitnessHero? hero,
    bool planKnown = true,
    bool force = false,
  }) async {
    if (!on) return;
    // Home rebuilds its inputs often: at most one pass a minute unless asked.
    final last = _lastHome;
    if (!force && last != null && _now().difference(last) < _homeEvery) return;
    _lastHome = _now();
    await overlay.resume();
    if (planKnown) await syncPlan(plan);
    await syncVo2(hero);
    await syncProfile();
    // After the plan: its days are the plan's in this reply.
    await _readTrainingWeek();
  }

  static String _sha(String s) => sha256.convert(utf8.encode(s)).toString();

  /// This week's and next week's planned runs from the block plan.
  /// [view] null (no plan) clears the server's copy once.
  Future<void> syncPlan(engine.BlockView? view) async {
    if (!on) return;
    final epoch = _epoch;
    final today = engine.dateOnly(_now());
    final monday = engine.addDays(today, 1 - today.weekday);
    final slots = planSlots(view, monday);
    final key = '${dayKey(today)}|${_sha(jsonEncode([dayKey(monday), slots]))}';
    String? sent;
    try {
      sent = await companion.store.read(planSentName);
    } catch (_) {}
    if (epoch != _epoch || sent == key) return;
    // Nothing planned and nothing ever sent: nothing to clear.
    if (slots.isEmpty && sent == null) return;
    // Same plan, new day: only the date part differs, resend once a day.
    final o = await overlay.client.putWeekPlan(dayKey(monday), slots);
    if (epoch != _epoch) return;
    if (o == OverlayOutcome.ok) {
      await companion.store.write(planSentName, key);
    } else if (o == OverlayOutcome.refused) {
      // A 422 will be a 422 again for the same plan: do not send it every pass.
      await companion.store.write(planSentName, key);
    } else if (o == OverlayOutcome.off) {
      await overlay.markServerOff();
    }
  }

  /// The planned sessions in [monday, monday + 13] as the contract's slots.
  @visibleForTesting
  static List<Map<String, Object?>> planSlots(
    engine.BlockView? view,
    DateTime monday,
  ) {
    if (view == null) return const [];
    final end = engine.addDays(monday, 13);
    final out = <Map<String, Object?>>[];
    for (final s in view.all) {
      final d = engine.dateOnly(s.date);
      if (d.isBefore(monday) || d.isAfter(end)) continue;
      out.add({
        'slot_id': s.session.id,
        'date': dayKey(d),
        'kind': 'run',
        'title': _clip(s.session.name, 60),
        'size': _clip(s.session.size, 24),
        'state': switch (s.status) {
          engine.BlockStatus.done => 'done',
          engine.BlockStatus.missed => 'skipped',
          _ => 'planned',
        },
      });
    }
    out.sort(
      (a, b) => '${a['date']}${a['slot_id']}'.compareTo(
        '${b['date']}${b['slot_id']}',
      ),
    );
    return out.take(28).toList();
  }

  /// At most [n] characters, never cutting a surrogate pair in half.
  static String _clip(String s, int n) {
    if (s.length <= n) return s;
    var end = n;
    final last = s.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return s.substring(0, end);
  }

  /// `vo2` from [engine.FitnessHero], when it changed. No figure (none yet,
  /// or history not read) sends nothing: it must never clear the server's
  /// copy (see [sendVo2] for the one case that does, to replace it).
  Future<void> syncVo2(engine.FitnessHero? hero) async {
    if (hero == null) return;
    return sendVo2(
      vo2: hero.vo2,
      sourceLabel: hero.sourceLabel,
      asOf: hero.asOf,
    );
  }

  /// Sends the VO2 estimate when its value, method or date changed. The
  /// Cooper test is `cooper`; every run-derived estimate is `vdot`.
  Future<void> sendVo2({
    required double vo2,
    required String sourceLabel,
    required DateTime asOf,
  }) async {
    if (!on) return;
    final epoch = _epoch;
    final day = engine.dateOnly(asOf);
    if (day.isAfter(engine.dateOnly(_now()))) return;
    final value = (vo2 * 10).round() / 10;
    if (value < 10 || value > 90) return;
    final method = sourceLabel == 'Cooper test' ? 'cooper' : 'vdot';
    final key = '$value|$method|${dayKey(day)}';
    String? sent;
    try {
      sent = await companion.store.read(vo2SentName);
    } catch (_) {}
    if (epoch != _epoch || sent == key) return;
    // The server ignores an as_of older than the one it holds, so a reading
    // that moved back (run deleted or re-judged), or with no record of what
    // it holds (relink, reinstall), clears it first. A null is only ever
    // sent ahead of a value.
    final sentDay = sent?.split('|').last;
    if (sentDay == null || dayKey(day).compareTo(sentDay) < 0) {
      final cleared = await overlay.client.putProfile({'vo2': null});
      if (epoch != _epoch) return;
      if (cleared == OverlayOutcome.off) await overlay.markServerOff();
      if (cleared != OverlayOutcome.ok) return;
      await companion.store.delete(vo2SentName);
      if (epoch != _epoch) return;
    }
    final o = await overlay.client.putProfile({
      'vo2': {'value': value, 'method': method, 'as_of': dayKey(day)},
    });
    if (epoch != _epoch) return;
    if (o == OverlayOutcome.ok) {
      await companion.store.write(vo2SentName, key);
      await overlay.refresh();
    } else if (o == OverlayOutcome.off) {
      await overlay.markServerOff();
    }
  }

  /// Birth year and sex, only behind [kOverlaySendsAgeSex] and its own
  /// switch. Switch off, or a birth year or sex that went missing, sends
  /// nulls (the server then deletes both and every Health Age snapshot) and
  /// keeps trying until the server says ok.
  Future<void> syncProfile() {
    // One at a time: Home and the sub-switch must not race on the sent key.
    final run = (_profileTail ?? Future<void>.value()).then(
      (_) => _syncProfileNow(),
    );
    _profileTail = run.catchError((_) {});
    return run;
  }

  Future<void>? _profileTail;

  /// The age and sex body the server does not have yet, or null.
  Future<Map<String, Object?>?> _profileToSend() async {
    final s = _settings?.call();
    String? sent;
    var nullPending = false;
    try {
      sent = await companion.store.read(profileSentName);
      nullPending = await companion.store.read(profileNullPendingName) == '1';
    } catch (_) {}
    final sex = switch (s?.profileSex) {
      ProfileSex.male => 'm',
      ProfileSex.female => 'f',
      _ => null,
    };
    final by = s?.birthYear;
    final Map<String, Object?> body;
    if (ageSexOn && sex != null && by != null) {
      body = {'birth_year': by, 'sex': sex};
    } else {
      body = {'birth_year': null, 'sex': null};
      // Nothing was ever sent and nothing is pending: nothing to delete.
      final sentData =
          sent != null &&
          sent.contains('"birth_year":') &&
          !sent.contains('"birth_year":null');
      if (!nullPending && !sentData) return null;
    }
    return sent == jsonEncode(body) && !nullPending ? null : body;
  }

  /// Birth year and sex were taken back, here or in the profile settings, and
  /// the server still holds them.
  Future<bool> _nullUnsent() async {
    if (!kOverlaySendsAgeSex) return false;
    final body = await _profileToSend();
    return body != null && body['birth_year'] == null;
  }

  /// The page that shows [problem] was opened again.
  void clearProblem() => problem = null;

  Future<void> _syncProfileNow() async {
    if (!on || !kOverlaySendsAgeSex) return;
    final epoch = _epoch;
    final body = await _profileToSend();
    if (body == null || epoch != _epoch) return;
    final key = jsonEncode(body);
    final o = await overlay.client.putProfile(body);
    if (epoch != _epoch) return;
    if (o == OverlayOutcome.ok) {
      await companion.store.write(profileSentName, key);
      if (body['birth_year'] == null) {
        await companion.store.delete(profileNullPendingName);
      }
      await overlay.refresh();
    } else if (o == OverlayOutcome.off) {
      await overlay.markServerOff();
    }
  }

  @override
  void dispose() {
    companion.removeListener(_onCompanion);
    overlay.dispose();
    super.dispose();
  }
}
