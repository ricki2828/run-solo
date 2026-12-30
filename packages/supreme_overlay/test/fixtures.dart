import 'dart:convert';
import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

/// Tuesday 24 Nov 2026, 07:31 UTC. Yesterday (Mon 23) is the card's day.
final DateTime tue = DateTime(2026, 11, 24, 8, 30);

/// A full week of mixed kinds with habit history, as the server sends it.
Map<String, Object?> overlayJson({
  Object? healthAge,
  List<String> why = const [],
  List<Map<String, Object?>>? habits,
  Object? week,
}) => {
  'v': 1,
  'generated_at': '2026-11-24T07:31:00Z',
  'today': '2026-11-24',
  'editable_days': ['2026-11-21', '2026-11-22', '2026-11-23'],
  'habits':
      habits ??
      [
        h('2026-11-20', 'food', 'yes'),
        h('2026-11-20', 'sleep', 'no'),
        h('2026-11-20', 'alcohol', 'none'),
        h('2026-11-21', 'food', 'yes'),
        h('2026-11-21', 'sleep', 'yes'),
        h('2026-11-21', 'alcohol', 'lot'),
        h('2026-11-22', 'food', 'no'),
        h('2026-11-22', 'sleep', 'yes'),
        h('2026-11-22', 'alcohol', 'few'),
        h('2026-11-23', 'food', 'yes'),
      ],
  'week':
      week ??
      {
        'monday': '2026-11-23',
        'source': 'app_plan',
        'slots': [
          slot('w3s1', '2026-11-23', 'run', 'Easy run', '40 min', 'done'),
          slot('w3s2', '2026-11-24', 'run', '4 x 4 intervals', '4 reps'),
          slot('w3s3', '2026-11-25', 'gym', 'Lower body', '45 min'),
          slot('w3s4', '2026-11-26', 'rest', 'Rest', ''),
          slot('w3s5', '2026-11-27', 'race_sim', 'Race simulation', '60 min'),
          slot('w3s6', '2026-11-28', 'fixed', 'Hockey', '70 min'),
          slot('w3s7', '2026-11-29', 'run', 'Long run', '75 min'),
        ],
      },
  'health_age': healthAge,
  'why': why,
  'formula_v': 1,
  'a_future_key': {'ignored': true},
};

Map<String, Object?> h(
  String day,
  String row,
  String? value, {
  String source = 'run',
}) => {
  'day': day,
  'row': row,
  'value': value,
  'edited_at': '2026-11-24T07:30:12Z',
  'source': source,
};

Map<String, Object?> slot(
  String id,
  String date,
  String kind,
  String title,
  String size, [
  String state = 'planned',
]) => {
  'slot_id': id,
  'date': date,
  'kind': kind,
  'title': title,
  'size': size,
  'state': state,
  'source': 'app_plan',
};

Map<String, Object?> healthAgeJson({
  double? value = 41.2,
  int? chrono = 44,
  double offset = -2.8,
  double? change = -0.6,
}) => {
  'value': value,
  'chrono_age': value == null ? null : chrono,
  'offset_y': offset,
  'band_y': 3,
  'change_28d': change,
  'trend': false,
  'computed_on': '2026-11-24',
  'label': 'lifestyle score, population-median referent',
  'factors': [
    {'key': 'vo2', 'years': -2.1, 'status': 'ok'},
    {'key': 'z13', 'years': 0.4, 'status': 'estimated'},
    {'key': 'z45', 'years': -0.3, 'status': 'ok'},
    {'key': 'alcohol', 'years': 0.8, 'status': 'ok'},
    {'key': 'sleep', 'years': 0.2, 'status': 'ok'},
    {'key': 'food', 'years': 0.0, 'status': 'missing'},
  ],
};

/// A scripted transport. Handlers see each request; unmatched ones get 404.
class FakeTransport implements OverlayTransport {
  final List<OverlayRequest> sent = [];
  OverlayReply Function(OverlayRequest r)? handler;
  bool offline = false;

  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    sent.add(request);
    if (offline) throw const OverlayNetworkError();
    final h = handler;
    return h == null ? const OverlayReply(404) : h(request);
  }

  List<OverlayRequest> to(String method, String path) => [
    for (final r in sent)
      if (r.method == method && r.path == path) r,
  ];
}

OverlayReply jsonReply(Object body, [int status = 200]) =>
    OverlayReply(status, jsonEncode(body));

/// A transport that behaves like the server for GET and POST habits: it
/// keeps the rows it was sent, so a GET after a POST shows them.
FakeTransport serverLike(Map<String, Object?> Function() get) {
  final t = FakeTransport();
  Map<String, Map<String, Object?>>? rows;
  Map<String, Object?> current() {
    final base = get();
    rows ??= {
      for (final x in (base['habits'] as List).cast<Map<String, Object?>>())
        '${x['day']}|${x['row']}': x,
    };
    return {...base, 'habits': rows!.values.toList()};
  }

  t.handler = (r) {
    if (r.method == 'GET') return jsonReply(current());
    if (r.path == '/v1/overlay/off') {
      return jsonReply({'status': 'off', 'data': 'kept'});
    }
    if (r.path == '/v1/overlay/data') return jsonReply({'status': 'deleted'});
    if (r.method == 'POST') {
      current();
      final body = jsonDecode(r.body!) as Map;
      for (final e in (body['edits'] as List).cast<Map>()) {
        rows!['${e['day']}|${e['row']}'] = h(
          e['day'] as String,
          e['row'] as String,
          e['value'] as String?,
          source: 'run',
        );
      }
      return jsonReply({
        'results': [
          for (final e in body['edits'] as List)
            {'op_id': (e as Map)['op_id'], 'status': 'applied'},
        ],
        'habits': current()['habits'],
      });
    }
    return jsonReply({'status': 'ok'});
  };
  return t;
}

Directory tempDir() => Directory.systemTemp.createTempSync('overlay_test_');

OverlayController makeController(
  FakeTransport t,
  Directory dir, {
  DateTime? now,
  OverlayTimer? timer,
  Future<void> Function()? onUnauthorized,
  Future<String?> Function()? token,
  OverlayStateStore? store,
}) => OverlayController(
  client: OverlayClient(
    transport: t,
    token: token ?? () async => 'tok',
    onUnauthorized: onUnauthorized ?? () async {},
  ),
  dataDir: store == null ? dir : null,
  store: store,
  now: () => now ?? tue,
  timer: timer,
)..enabled = true;
