import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api/overlay_client.dart';
import 'model/habits.dart';
import 'model/overlay_snapshot.dart';
import 'store/overlay_cache.dart';
import 'store/overlay_outbox.dart';
import 'store/overlay_state_file.dart';
import 'util/days.dart';

typedef OverlayTimer = Timer Function(Duration after, void Function() run);

/// Owns the cache, the outbox and the client, and is what the widgets read.
///
/// Offline first: a tap lands in the outbox and on disk at once, the screen
/// shows the cache with the queued edits on top, and the server catches up
/// when it can. 404 hides everything; 401 goes to the host; nothing here ever
/// touches a token.
class OverlayController extends ChangeNotifier {
  OverlayController({
    required this.client,
    Directory? dataDir,
    OverlayStateStore? store,
    DateTime Function()? now,
    OverlayTimer? timer,
    this.random,
    OverlayBackoff? backoff,
  }) : assert(dataDir != null || store != null),
       _file = store ?? OverlayStateFile(dataDir!),
       _now = now ?? DateTime.now,
       _timer = timer ?? Timer.new,
       _backoff = backoff ?? OverlayBackoff();

  final OverlayClient client;
  final OverlayStateStore _file;
  final DateTime Function() _now;
  final OverlayTimer _timer;

  /// For tests: a seeded source for the op ids.
  final Random? random;
  final OverlayBackoff _backoff;

  OverlayCache _cache = OverlayCache();
  OverlayOutbox _outbox = OverlayOutbox();
  bool _loaded = false;
  bool _enabled = false;
  bool _flushAgain = false;
  bool _fresh = false;
  bool _disposed = false;

  /// Bumped by [clearLocal]: a reply that started before it is dropped.
  int _epoch = 0;

  /// Bumped by every successful habits POST: a GET that started before it
  /// may be older than the POST's own rows, so it is dropped.
  int _postSeq = 0;
  Timer? _retry;
  DateTime? _retryAt;
  DateTime? _editing;

  // ------------------------------------------------------------- state

  /// The host's own switch ("Daily check-in & Health Age"). Nothing shows
  /// and nothing is sent while it is off.
  bool get enabled => _enabled;
  set enabled(bool v) {
    if (_enabled == v) return;
    _enabled = v;
    notifyListeners();
  }

  bool get loaded => _loaded;
  OverlaySnapshot? get snapshot => _cache.snapshot;
  DateTime? get fetchedAt => _cache.fetchedAt;

  /// The server said 404 (off for this runner, or the server has it off).
  bool get serverOff => _cache.isOff;

  /// Everything is hidden unless the switch is on, a version-1 reply is held
  /// and the server has not said 404.
  bool get visible => _enabled && snapshot != null && !_cache.isOff;

  /// True until a fetch has worked in this run: what is shown is the cache,
  /// so the screen says "as of".
  bool get isCached => !_fresh;

  bool get hasPending => !_outbox.isEmpty;
  int get pendingCount => _outbox.length;
  DateTime? get nextRetryAt => _retryAt;

  DateTime get today => dateOnly(_now());

  /// M-3 .. M-1. The server's list when it is for today's date; otherwise
  /// worked out from the phone's date (the cache is a day or more old).
  List<DateTime> get editableDays {
    final s = snapshot;
    if (s != null && s.today == today && s.editableDays.isNotEmpty) {
      return s.editableDays;
    }
    return [for (var i = 3; i >= 1; i--) addDays(today, -i)];
  }

  /// The day the check-in card asks about: yesterday.
  DateTime get yesterday => addDays(today, -1);

  bool isEditable(DateTime day) => editableDays.contains(dateOnly(day));

  /// A day the runner opened from the week strip to change. Null otherwise.
  DateTime? get editingDay => _editing;
  set editingDay(DateTime? d) {
    final v = d == null ? null : dateOnly(d);
    if (v == _editing) return;
    _editing = v;
    notifyListeners();
  }

  // ------------------------------------------------------------- reads

  /// The answer shown for (day, row): a queued edit first, then the cache.
  /// Null is unanswered (a cleared row is unanswered too).
  String? valueOf(DateTime day, HabitRow row) {
    final k = dayKey(day);
    final queued = _outbox.edit(k, row);
    if (queued != null) return queued.value;
    return snapshot?.valueOf(k, row);
  }

  bool notSaved(DateTime day, HabitRow row) =>
      _outbox.notSaved(dayKey(day), row);

  /// Waiting to reach the server.
  bool isPending(DateTime day, HabitRow row) =>
      _outbox.edit(dayKey(day), row) != null;

  int answeredRows(DateTime day) => [
    for (final r in HabitRow.values)
      if (valueOf(day, r) != null) r,
  ].length;

  bool dayComplete(DateTime day) => answeredRows(day) == HabitRow.values.length;

  // ------------------------------------------------------------- life

  /// Loads the file, then sends what is queued and fetches. Call on open.
  Future<void> open() async {
    await _load();
    await sync();
  }

  Future<void>? _loading;

  Future<void> _load() => _loaded
      ? Future.value()
      : _loading ??= _read().whenComplete(() => _loading = null);

  Future<void> _read() async {
    final epoch = _epoch;
    final doc = await _file.read();
    if (_disposed || epoch != _epoch) return; // deleted meanwhile
    _cache = OverlayCache.fromJson(doc);
    _outbox = OverlayOutbox.fromJson(doc);
    if (_outbox.prune(_now()) > 0) await _persist();
    if (_disposed || epoch != _epoch) return;
    _loaded = true;
    notifyListeners();
  }

  /// App came back to the front.
  Future<void> resume() => _loaded ? sync() : open();

  /// The phone is back online (or the host thinks it may be).
  Future<void> onConnectivityRestored() => sync();

  /// Flush first (so the fetch shows our edits), then fetch.
  Future<void> sync() async {
    if (!_enabled) return;
    await flush();
    await refresh();
  }

  /// `GET /v1/overlay`.
  Future<void> refresh() async {
    if (!_enabled) return;
    final epoch = _epoch;
    final seq = _postSeq;
    final r = await client.fetch();
    if (_disposed || epoch != _epoch || !_enabled) return;
    if (seq != _postSeq && r.outcome == OverlayOutcome.ok) {
      // An edit landed while this read was out: this copy may be older.
      unawaited(refresh());
      return;
    }
    switch (r.outcome) {
      case OverlayOutcome.ok:
        _cache.store(r.json!, _now());
        _fresh = true;
        await _persist();
        notifyListeners();
        if (!_outbox.isEmpty) unawaited(flush());
      case OverlayOutcome.off:
        _cache.markOff(_now());
        await _persist();
        notifyListeners();
      case OverlayOutcome.refused:
      // Not a version-1 reply: no data. Keep the cache as it was.
      case OverlayOutcome.unauthorized:
      case OverlayOutcome.retry:
        break;
    }
  }

  /// One tap. Saves the row at once: queued, written to disk, then sent.
  /// Tapping the answer already shown clears the row. False when the day is
  /// not editable.
  Future<bool> setHabit(DateTime day, HabitRow row, String? value) async {
    final d = dateOnly(day);
    if (!isEditable(d) || !row.accepts(value)) return false;
    _outbox.enqueue(dayKey(d), row, value, _now(), random: random);
    await _persist();
    notifyListeners();
    unawaited(flush());
    return true;
  }

  /// Sends what is queued, up to 20 a call, until the queue is empty or a
  /// call fails.
  Future<void> flush() {
    if (!_enabled || !_loaded) return Future.value();
    final running = _inFlight;
    if (running != null) {
      // Another edit landed mid-call: it goes in the same loop's next pass.
      _flushAgain = true;
      return running;
    }
    final f = _flushLoop().whenComplete(() => _inFlight = null);
    _inFlight = f;
    return f;
  }

  Future<void>? _inFlight;

  Future<void> _flushLoop() async {
    do {
      _flushAgain = false;
      if (_outbox.prune(_now()) > 0) await _persist();
      if (_outbox.isEmpty) break;
      final batch = _outbox.batch();
      final epoch = _epoch;
      final r = await client.postHabits(batch);
      if (_disposed || epoch != _epoch || !_enabled) return;
      switch (r.outcome) {
        case OverlayOutcome.ok:
          _postSeq++;
          _backoff.succeeded();
          _cancelRetry();
          for (final e in batch) {
            final s = r.statuses[e.opId];
            if (s != null) _outbox.settle(e.opId, s);
          }
          final habits = r.habits;
          final raw = _cache.raw;
          if (habits != null && raw != null) {
            _cache.raw = {...raw, 'habits': habits};
            _cache.fetchedAt = _now();
          }
          await _persist();
          notifyListeners();
          // Unknown or missing status: still queued, so back off, never spin.
          final unsettled = batch.any((e) => _outbox.hasOp(e.opId));
          if (unsettled) {
            _scheduleRetry();
            return;
          }
          if (!_outbox.isEmpty) _flushAgain = true;
        case OverlayOutcome.refused:
          // The whole body was refused: nothing in it will ever go through.
          for (final e in batch) {
            _outbox.settle(e.opId, 'rejected');
          }
          await _persist();
          notifyListeners();
          _flushAgain = !_outbox.isEmpty;
        case OverlayOutcome.off:
          _cache.markOff(_now());
          await _persist();
          notifyListeners();
          return;
        case OverlayOutcome.unauthorized:
          return;
        case OverlayOutcome.retry:
          _scheduleRetry();
          return;
      }
    } while (_flushAgain);
  }

  void _scheduleRetry() {
    final wait = _backoff.failed();
    _retry?.cancel();
    _retryAt = _now().add(wait);
    _retry = _timer(wait, () {
      _retry = null;
      _retryAt = null;
      unawaited(flush());
    });
  }

  void _cancelRetry() {
    _retry?.cancel();
    _retry = null;
    _retryAt = null;
  }

  // ------------------------------------------------------- on / off

  /// A call elsewhere (the plan or profile send) got 404: the server has the
  /// overlay off for this runner. Hides everything; the queue is kept.
  Future<void> markServerOff() async {
    _cache.markOff(_now());
    await _persist();
    notifyListeners();
  }

  /// `PUT /v1/overlay`. On success the cache is fetched.
  Future<OverlayOutcome> turnOn() async {
    final o = await client.turnOn();
    if (o == OverlayOutcome.ok) {
      _enabled = true;
      _cache.offSince = null;
      notifyListeners();
      await open();
    }
    return o;
  }

  /// Switched off: the server keeps every row and the phone's copy goes, once
  /// the server has said yes. Queued answers are sent first; while any cannot
  /// be, it stays on, since they would be lost with the copy.
  Future<OverlayOutcome> turnOff() async {
    if (_enabled) {
      // The queue may still be only in the file, just after a start.
      await _load();
      await flush();
      if (hasPending && !serverOff) return OverlayOutcome.retry;
    }
    return _off(client.turnOff);
  }

  /// Deletes every row on the server, then the phone's copy. Works switched
  /// off too.
  Future<OverlayOutcome> deleteData() => _off(client.deleteData);

  Future<OverlayOutcome> _off(Future<OverlayOutcome> Function() call) async {
    final o = await call();
    if (o == OverlayOutcome.ok) {
      await clearLocal();
      _enabled = false;
      notifyListeners();
    }
    return o;
  }

  /// Forgets the cache and the queue and deletes the file (host: the
  /// companion was turned off or the token was wiped).
  Future<void> clearLocal() async {
    _epoch++;
    _cancelRetry();
    _cache.clear();
    _outbox.clear();
    _fresh = false;
    _editing = null;
    await _file.delete();
    notifyListeners();
  }

  Future<void> _persist() =>
      _file.write({'cache': _cache.toJson(), 'outbox': _outbox.toJson()});

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    super.dispose();
  }
}
