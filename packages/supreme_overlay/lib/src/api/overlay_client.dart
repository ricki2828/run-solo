import 'dart:convert';

import 'package:meta/meta.dart';

import '../model/habits.dart';

/// A call for the host to make. [path] is relative to the host's own base
/// address, which this package never sees.
@immutable
class OverlayRequest {
  const OverlayRequest({
    required this.method,
    required this.path,
    this.headers = const {},
    this.body,
  });
  final String method;
  final String path;
  final Map<String, String> headers;
  final String? body;
}

@immutable
class OverlayReply {
  const OverlayReply(this.status, [this.body = '']);
  final int status;
  final String body;

  bool get ok => status >= 200 && status < 300;

  Object? get json {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

/// Thrown by a transport when no answer arrived (offline, timeout).
class OverlayNetworkError implements Exception {
  const OverlayNetworkError();
}

/// The host's own HTTP. Throws [OverlayNetworkError] when nothing came back.
abstract class OverlayTransport {
  Future<OverlayReply> send(OverlayRequest request);
}

/// How a call ended, in the terms the controller acts on.
enum OverlayOutcome {
  /// 2xx.
  ok,

  /// 404: the overlay is off for this runner (or the server has it off).
  off,

  /// 401: handed to the host's `onUnauthorized`. The token is not touched here.
  unauthorized,

  /// 422 or 413: the server refused the body.
  refused,

  /// 429, 5xx or no answer: try again later.
  retry,
}

OverlayOutcome outcomeOf(OverlayReply r) {
  if (r.ok) return OverlayOutcome.ok;
  return switch (r.status) {
    401 => OverlayOutcome.unauthorized,
    404 => OverlayOutcome.off,
    413 || 422 => OverlayOutcome.refused,
    _ => OverlayOutcome.retry,
  };
}

/// What `POST /v1/overlay/habits` said.
@immutable
class HabitsResult {
  const HabitsResult(this.outcome, {this.statuses = const {}, this.habits});
  final OverlayOutcome outcome;

  /// op_id -> `applied` | `stale` | `rejected`.
  final Map<String, String> statuses;

  /// The reply's current rows, when it carried them.
  final List<Object?>? habits;
}

/// The overlay routes, over a host transport. 401 goes to [onUnauthorized];
/// this class never deletes or changes a token.
class OverlayClient {
  OverlayClient({
    required this.transport,
    required this.token,
    required this.onUnauthorized,
  });

  final OverlayTransport transport;
  final Future<String?> Function() token;
  final Future<void> Function() onUnauthorized;

  Future<({OverlayOutcome outcome, OverlayReply? reply})> _call(
    String method,
    String path, {
    Object? body,
  }) async {
    final t = await token();
    if (t == null) return (outcome: OverlayOutcome.unauthorized, reply: null);
    try {
      final r = await transport.send(
        OverlayRequest(
          method: method,
          path: path,
          headers: {
            'Accept': 'application/json',
            if (body != null) 'Content-Type': 'application/json',
            'Authorization': 'Bearer $t',
          },
          body: body == null ? null : jsonEncode(body),
        ),
      );
      final o = outcomeOf(r);
      if (o == OverlayOutcome.unauthorized) await onUnauthorized();
      return (outcome: o, reply: r);
    } on OverlayNetworkError {
      return (outcome: OverlayOutcome.retry, reply: null);
    }
  }

  /// `GET /v1/overlay`. The raw reply map on success (the caller keeps it
  /// whole); a version other than 1 is [OverlayOutcome.refused] with no data.
  Future<({OverlayOutcome outcome, Map<String, Object?>? json})> fetch() async {
    final r = await _call('GET', '/v1/overlay');
    if (r.outcome != OverlayOutcome.ok) return (outcome: r.outcome, json: null);
    final j = r.reply!.json;
    if (j is! Map<String, Object?> || j['v'] != 1) {
      return (outcome: OverlayOutcome.refused, json: null);
    }
    return (outcome: OverlayOutcome.ok, json: j);
  }

  /// `PUT /v1/overlay` (turn on).
  Future<OverlayOutcome> turnOn() async => (await _call(
    'PUT',
    '/v1/overlay',
    body: const <String, Object?>{},
  )).outcome;

  /// `POST /v1/overlay/off`: hidden and nothing more is sent, every row stays
  /// on the server. Idempotent. Only the server's own words count: an older
  /// server answers 404, and falling back to `DELETE /v1/overlay` there would
  /// wipe the rows.
  Future<OverlayOutcome> turnOff() async =>
      _said(await _call('POST', '/v1/overlay/off'), 'data', 'kept');

  /// `DELETE /v1/overlay/data`: every app's rows on the server go, and it is
  /// switched off. Only from a button that says so. Idempotent.
  Future<OverlayOutcome> deleteData() async =>
      _said(await _call('DELETE', '/v1/overlay/data'), 'status', 'deleted');

  static OverlayOutcome _said(
    ({OverlayOutcome outcome, OverlayReply? reply}) r,
    String key,
    String value,
  ) {
    if (r.outcome == OverlayOutcome.unauthorized) return r.outcome;
    final j = r.outcome == OverlayOutcome.ok ? r.reply?.json : null;
    return j is Map && j[key] == value
        ? OverlayOutcome.ok
        : OverlayOutcome.retry;
  }

  /// `POST /v1/overlay/habits` with up to 20 edits.
  Future<HabitsResult> postHabits(List<HabitEdit> edits) async {
    final r = await _call(
      'POST',
      '/v1/overlay/habits',
      body: {
        'edits': [for (final e in edits) e.toWire()],
      },
    );
    if (r.outcome != OverlayOutcome.ok) return HabitsResult(r.outcome);
    final j = r.reply!.json;
    final statuses = <String, String>{};
    if (j is Map && j['results'] is List) {
      for (final x in j['results'] as List) {
        if (x is Map && x['op_id'] is String && x['status'] is String) {
          statuses[x['op_id'] as String] = x['status'] as String;
        }
      }
    }
    return HabitsResult(
      OverlayOutcome.ok,
      statuses: statuses,
      habits: j is Map && j['habits'] is List ? j['habits'] as List : null,
    );
  }

  /// `PUT /v1/overlay/week-plan`. [slots] are wire maps (slot_id, date, kind,
  /// title, size, state).
  Future<OverlayOutcome> putWeekPlan(
    String monday,
    List<Map<String, Object?>> slots,
  ) async => (await _call(
    'PUT',
    '/v1/overlay/week-plan',
    body: {'monday': monday, 'slots': slots},
  )).outcome;

  /// `PUT /v1/overlay/profile`. Omitted keys stay as they are on the server;
  /// a key set to null deletes it.
  Future<OverlayOutcome> putProfile(Map<String, Object?> body) async =>
      (await _call('PUT', '/v1/overlay/profile', body: body)).outcome;
}
