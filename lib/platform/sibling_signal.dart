import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'health_app.dart';

/// Health Supreme sibling signal, contract v1 (`sibling_signal_v1.json`).
///
/// Run tells Health Supreme when a run starts, ends, is edited or deleted so
/// Health can show it live and not count it twice. Fire and forget: the call
/// is a Binder `ContentResolver.call` made in Kotlin; Health identifies Run by
/// its uid, so nothing secret travels. Never throws, never blocks the UI, and
/// is a no-op when Health Supreme is not installed. Independent of Health
/// Connect settings, of whether Health is linked, and of companion enrolment.
enum SiblingEvent { start, end, edit, delete }

const int kSiblingSignalVersion = 1;
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

/// The extras Health expects, or null when the inputs break the contract
/// (bad id, an end/edit/delete without [end], an end before [start], a start
/// carrying an end). An end in the same second as [start] is sent as start+1. [app] is `run` or `gym`; `kind` always equals it.
Map<String, Object>? encodeSiblingSignal({
  required String app,
  required String id,
  required SiblingEvent event,
  required DateTime start,
  DateTime? end,
  required DateTime sentAt,
}) {
  // Sub-second or zero-length sessions truncate to equal seconds: send end =
  // start + 1 so a valid event still goes out.
  final startTs = _secs(start);
  var endTs = end == null ? null : _secs(end);
  if (event != SiblingEvent.start && endTs != null && endTs == startTs) {
    endTs = startTs + 1;
  }
  final extras = <String, Object>{
    'v': kSiblingSignalVersion,
    'app': app,
    'id': id,
    'event': event.name,
    'kind': app,
    'start_ts': startTs,
    if (event != SiblingEvent.start && endTs != null) 'end_ts': endTs,
    'sent_at': _secs(sentAt),
  };
  return validateSiblingExtras(extras) == null ? extras : null;
}

int _secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// Null when [extras] satisfy the contract, else a short reason.
String? validateSiblingExtras(Map<String, Object?> extras) {
  if (extras['v'] != kSiblingSignalVersion) return 'version';
  final app = extras['app'];
  if (app != 'run' && app != 'gym') return 'app';
  if (extras['kind'] != app) return 'kind';
  final id = extras['id'];
  if (id is! String || !_idPattern.hasMatch(id)) return 'id';
  final event = extras['event'];
  if (event is! String || !SiblingEvent.values.any((e) => e.name == event)) {
    return 'event';
  }
  final start = extras['start_ts'];
  final sent = extras['sent_at'];
  if (start is! int || sent is! int) return 'ts';
  final end = extras['end_ts'];
  if (event == 'start') {
    if (end != null) return 'end_ts';
    return null;
  }
  if (end is! int) return 'end_ts';
  if (end <= start) return 'end_before_start';
  return null;
}

/// Hands extras to native. Returns false when it could not be delivered.
abstract class SiblingSignalTransport {
  Future<bool> send(Map<String, Object> extras);
}

class ChannelSiblingSignalTransport implements SiblingSignalTransport {
  const ChannelSiblingSignalTransport();

  @override
  Future<bool> send(Map<String, Object> extras) async {
    try {
      return await HealthApp.channel.invokeMethod<bool>('signal', extras) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

class SiblingSignal {
  SiblingSignal({
    required this.app,
    SiblingSignalTransport? transport,
    Future<bool> Function()? installed,
    DateTime Function()? now,
  }) : _transport = transport ?? const ChannelSiblingSignalTransport(),
       _installed = installed ?? HealthApp.installed,
       _now = now ?? DateTime.now;

  final String app;
  final SiblingSignalTransport _transport;
  final Future<bool> Function() _installed;
  final DateTime Function() _now;

  Future<void> start(String id, DateTime start) =>
      _emit(SiblingEvent.start, id, start, null);

  Future<void> end(String id, DateTime start, DateTime end) =>
      _emit(SiblingEvent.end, id, start, end);

  /// After an edit of the session's times: the new [start] and [end].
  Future<void> edit(String id, DateTime start, DateTime end) =>
      _emit(SiblingEvent.edit, id, start, end);

  /// A deleted session: its original [start] and [end].
  Future<void> delete(String id, DateTime start, DateTime end) =>
      _emit(SiblingEvent.delete, id, start, end);

  Future<void> _emit(
    SiblingEvent event,
    String id,
    DateTime start,
    DateTime? end,
  ) async {
    try {
      final extras = encodeSiblingSignal(
        app: app,
        id: id,
        event: event,
        start: start,
        end: end,
        sentAt: _now(),
      );
      if (extras == null) return;
      if (!await _installed()) return;
      await _transport.send(extras);
    } catch (e) {
      debugPrint('sibling signal: ${event.name} failed ($e)');
    }
  }
}
