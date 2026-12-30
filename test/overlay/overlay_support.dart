import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/intervals_icu.dart';
import 'package:run_solo/state/overlay_host.dart';
import 'package:run_solo/state/settings.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../helpers.dart';
import '../state/companion_test.dart' show FakeCompanionHttp, enrolNow;

/// Test clock for the overlay: the same day as the rest of the app tests,
/// Thursday 24 Sep 2026. Yesterday (the card's day) is Wed 23 Sep.
DateTime get overlayToday => DateTime(2026, 9, 24);

String _d(DateTime d) => dayKey(d);

Map<String, Object?> _h(String day, String row, String? v) => {
  'day': day,
  'row': row,
  'value': v,
  'edited_at': '2026-09-24T07:30:12Z',
  'source': 'telegram',
};

Map<String, Object?> _slot(
  String id,
  DateTime date,
  String kind,
  String title,
  String size, [
  String state = 'planned',
]) => {
  'slot_id': id,
  'date': _d(date),
  'kind': kind,
  'title': title,
  'size': size,
  'state': state,
  'source': 'app_plan',
};

/// A realistic `GET /v1/overlay` for Thu 24 Sep 2026: a full week of mixed
/// kinds (two runs, a gym day, a rest day, a race sim, hockey), two answered
/// days and Wednesday (yesterday) answered per [yesterday].
Map<String, Object?> overlayReply({
  Map<String, String?> yesterday = const {},
  Object? healthAge,
  List<String> why = const ['need_vo2'],
}) {
  final today = overlayToday;
  final monday = today.subtract(Duration(days: today.weekday - 1));
  DateTime day(int i) => DateTime(monday.year, monday.month, monday.day + i);
  final y = _d(DateTime(today.year, today.month, today.day - 1));
  final habits = <Map<String, Object?>>[
    for (final (i, v) in [
      (0, ['yes', 'yes', 'none']),
      (1, ['yes', 'no', 'few']),
    ])
      for (final (j, row) in ['food', 'sleep', 'alcohol'].indexed)
        _h(_d(day(i)), row, v[j]),
    for (final e in yesterday.entries) _h(y, e.key, e.value),
  ];
  // Mon 21 and Tue 22 are answered above; Wed 23 (yesterday) comes from
  // [yesterday].
  return {
    'v': 1,
    'generated_at': '2026-09-24T07:31:00Z',
    'today': _d(today),
    'editable_days': [
      for (var i = 3; i >= 1; i--)
        _d(DateTime(today.year, today.month, today.day - i)),
    ],
    'habits': habits,
    'week': {
      'monday': _d(monday),
      'source': 'app_plan',
      'slots': [
        _slot('w2s1', day(0), 'run', 'Easy run', '40 min', 'done'),
        _slot('w2s2', day(1), 'gym', 'Lower body', '45 min', 'done'),
        _slot('w2s3', day(2), 'rest', 'Rest', ''),
        _slot('w2s4', day(3), 'run', 'Norwegian 4x4', '4 reps'),
        _slot('w2s5', day(4), 'race_sim', 'Race simulation', '60 min'),
        _slot('w2s6', day(5), 'fixed', 'Hockey', '70 min'),
        _slot('w2s7', day(6), 'run', 'Long run', '75 min'),
      ],
    },
    'health_age': healthAge,
    'why': why,
    'formula_v': 1,
  };
}

Map<String, Object?> healthAgeReply({
  double? value = 41.2,
  double offset = -2.8,
  double? change = -0.6,
}) => {
  'value': value,
  'chrono_age': value == null ? null : 44,
  'offset_y': offset,
  'band_y': 3,
  'change_28d': change,
  'trend': false,
  'computed_on': '2026-09-24',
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

/// The coach's `GET /v1/me/next-session` body, with or without the
/// `"overlay": true` key.
String nextSessionBody({
  required bool overlay,
  bool empty = false,
  bool derived = false,
}) => empty
    ? '{"v":1,"generated_at":"2026-09-24T09:00:00Z","next_session":null,'
          '"coach_line":null${overlay ? ',"overlay":true' : ''}}'
    : '{"v":1,"generated_at":"2026-09-24T09:00:00Z","next_session":'
          '{"date":"2026-09-26","type":"quality","minutes":null,"distance_m":6000,'
          '"week":3,"weeks":4,"moved":false,"original_date":null,'
          '"label":"Quality session, 6 km"${derived ? ',"derived":true' : ''}},"coach_line":{"kind":"run",'
          '"headline":"Easy run done right","body":"Your heart rate stayed low '
          'the whole way. Keep it like this.","sent_at":"2026-09-24T05:46:00Z"}'
          '${overlay ? ',"overlay":true' : ''}}';

/// One session of `GET /v1/overlay/training-week`.
Map<String, Object?> sportDay(
  String date,
  String kind, {
  bool done = true,
  double? strain,
  int? minutes,
  String? type,
}) => {
  'date': date,
  'kind': kind,
  'state': done ? 'done' : 'planned',
  'strain': strain,
  'estimated': true,
  'minutes': minutes,
  'type': ?type,
};

/// Thu 24 Sep 2026: gym, run and hockey done, a run today, the hard run on
/// Saturday (moved from Friday in [coachWeek] fixtures) and a long one.
Map<String, Object?> trainingReply({
  double? usual,
  int usualWeeks = 1,
  String monday = '2026-09-21',
  List<Map<String, Object?>>? sessions,
}) => {
  'v': 1,
  'monday': monday,
  'today': '2026-09-24',
  'sessions':
      sessions ??
      [
        sportDay('2026-09-21', 'gym', strain: 3.8, minutes: 46),
        sportDay('2026-09-22', 'run', strain: 4.0, minutes: 30),
        sportDay('2026-09-23', 'hockey', strain: 12, minutes: 90),
        sportDay(
          '2026-09-24',
          'run',
          done: false,
          strain: 4.4,
          minutes: 33,
          type: 'easy',
        ),
        sportDay(
          '2026-09-26',
          'run',
          done: false,
          strain: 5.6,
          minutes: 42,
          type: 'quality',
        ),
        sportDay(
          '2026-09-27',
          'run',
          done: false,
          strain: 9.1,
          minutes: 68,
          type: 'long',
        ),
      ],
  'usual': usual,
  'usual_weeks': usualWeeks,
  'usual_needs': 3,
};

/// A fake companion server for the overlay routes, on top of the companion
/// test fake. Keeps the habit rows it is sent.
class FakeOverlayServer {
  FakeOverlayServer({
    Map<String, Object?> Function()? reply,
    this.offered = true,
    this.emptyNext = false,
    this.derivedNext = false,
  }) : _reply = reply ?? (() => overlayReply());

  final Map<String, Object?> Function() _reply;
  bool offered;

  /// The coach has no session and no line today (the overlay is still offered).
  bool emptyNext;

  /// The next session is from the coach's own default week.
  bool derivedNext;
  bool overlayOn = false;
  int overlayStatus = 200;

  /// `status` of a coach-week undo; null answers 503.
  String? undo = 'applied';

  /// `GET /v1/overlay/training-week`; null answers 404, as an older server.
  Map<String, Object?>? training;
  final Map<String, Map<String, Object?>> rows = {};
  final List<CompanionRequest> seen = [];

  CompanionReply handle(CompanionRequest r) {
    seen.add(r);
    final p = r.uri.path;
    if (p == '/v1/me/next-session') {
      return CompanionReply(
        200,
        nextSessionBody(
          overlay: offered,
          empty: emptyNext,
          derived: derivedNext,
        ),
      );
    }
    if (p.startsWith('/v1/overlay')) {
      if (overlayStatus != 200) return CompanionReply(overlayStatus);
      switch ((r.method, p)) {
        case ('PUT', '/v1/overlay'):
          overlayOn = true;
          return CompanionReply(200, jsonEncode(_withRows()));
        case ('POST', '/v1/overlay/off'):
          overlayOn = false;
          return const CompanionReply(200, '{"status":"off","data":"kept"}');
        case ('DELETE', '/v1/overlay/data'):
          overlayOn = false;
          rows.clear();
          return const CompanionReply(200, '{"status":"deleted"}');
        case ('GET', '/v1/overlay'):
          return overlayOn
              ? CompanionReply(200, jsonEncode(_withRows()))
              : const CompanionReply(404, '{"detail":"not found"}');
        case ('POST', '/v1/overlay/habits'):
          final body = jsonDecode(utf8.decode(r.body!)) as Map;
          final results = <Map<String, Object?>>[];
          for (final e in (body['edits'] as List).cast<Map>()) {
            rows['${e['day']}|${e['row']}'] = _h(
              e['day'] as String,
              e['row'] as String,
              e['value'] as String?,
            );
            results.add({'op_id': e['op_id'], 'status': 'applied'});
          }
          return CompanionReply(
            200,
            jsonEncode({'results': results, 'habits': _withRows()['habits']}),
          );
        case ('GET', '/v1/overlay/training-week'):
          return training == null
              ? const CompanionReply(404, '{"detail":"not found"}')
              : CompanionReply(200, jsonEncode(training));
        case ('POST', '/v1/overlay/coach-week/undo'):
          return undo == null
              ? const CompanionReply(503)
              : CompanionReply(200, '{"status":"$undo"}');
        case ('PUT', '/v1/overlay/week-plan'):
          return const CompanionReply(200, '{"status":"ok","slots":0}');
        case ('PUT', '/v1/overlay/profile'):
          return const CompanionReply(200, '{"status":"ok"}');
      }
    }
    return FakeCompanionHttp().defaultReply(r);
  }

  Map<String, Object?> _withRows() {
    final base = _reply();
    final merged = {
      for (final h in (base['habits'] as List).cast<Map<String, Object?>>())
        '${h['day']}|${h['row']}': h,
      ...rows,
    };
    return {...base, 'habits': merged.values.toList()};
  }

  List<CompanionRequest> to(String method, String path) => [
    for (final r in seen)
      if (r.method == method && r.uri.path == path) r,
  ];
}

class OverlayRig {
  OverlayRig(this.server, this.http, this.companion, this.host, this.dir);
  final FakeOverlayServer server;
  final FakeCompanionHttp http;
  final CompanionController companion;
  final OverlayHost host;
  final Directory dir;
  MemorySecretStore get secrets => companion.store as MemorySecretStore;

  Future<void> dispose() async {
    host.dispose();
    companion.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

/// An enrolled companion, an overlay host over it and a fake server. Call
/// inside `tester.runAsync` in widget tests (real file IO).
Future<OverlayRig> overlayRig({
  FakeOverlayServer? server,
  bool switchedOn = false,
  bool fetch = true,
  bool memoryStore = false,
  AppSettings Function()? settingsOf,
}) async {
  final srv = server ?? FakeOverlayServer();
  final http = FakeCompanionHttp()..handler = srv.handle;
  final store = MemorySecretStore();
  final ctl = CompanionController(
    store: store,
    transfer: FakeTransferGateway(),
    client: CompanionClient(baseUrl: 'https://c.test', http: http),
    pollEvery: Duration.zero,
    now: now,
  );
  await enrolNow(ctl);
  await ctl.refreshNext();
  final dir = Directory.systemTemp.createTempSync('overlay_app_test_');
  if (switchedOn) {
    srv.overlayOn = true;
    await store.write(OverlayHost.switchName, '1');
  }
  final host = OverlayHost(
    companion: ctl,
    dataDir: dir,
    now: now,
    settingsOf: settingsOf,
    stateStore: memoryStore ? MemoryOverlayStateStore() : null,
  );
  await host.load();
  if (switchedOn && fetch) await host.overlay.open();
  return OverlayRig(srv, http, ctl, host, dir);
}

/// A companion HTTP fake wired to [server].
FakeCompanionHttp rigHttp(FakeOverlayServer server) =>
    FakeCompanionHttp()..handler = server.handle;
