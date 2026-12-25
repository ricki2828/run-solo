import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/screens/companion_screen.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/intervals_icu.dart';

import '../helpers.dart';
import 'companion_test.dart' show FakeCompanionHttp, enrolNow;

/// The server has handled the call; its answer is late or lost.
class _LateHttp extends FakeCompanionHttp {
  Future<void> Function(CompanionRequest r)? answer;

  @override
  Future<CompanionReply> send(CompanionRequest req) async {
    final r = await super.send(req);
    await answer?.call(req);
    return r;
  }
}

/// A store that refuses to keep the off.
class _FullStore extends MemorySecretStore {
  @override
  Future<void> write(String name, String value) async {
    if (name == CompanionController.otherSportsForgetName) throw 'full';
    return super.write(name, value);
  }
}

/// "Coach may use my other sports": the server holds the answer.
void main() {
  late _LateHttp http;
  late MemorySecretStore secrets;
  late CompanionController ctl;

  /// What the server holds; null: it does not know the switch.
  bool? held;

  /// It answers "ok" but may not turn it on.
  var allowed = true;
  int consent = 3;

  CompanionController make() => CompanionController(
    store: secrets,
    transfer: FakeTransferGateway(),
    client: CompanionClient(baseUrl: 'https://c.test', http: http),
    pollEvery: Duration.zero,
  );

  setUp(() {
    held = false;
    allowed = true;
    consent = 3;
    final plain = FakeCompanionHttp();
    http = _LateHttp();
    http.handler = (r) {
      if (r.uri.path == '/v1/me/settings' && r.method == 'PUT') {
        final v = http.bodyOf(r)['other_sports'];
        if (v is bool) held = v && allowed;
        return const CompanionReply(200, '{"status":"ok"}');
      }
      if (r.uri.path == '/v1/me' && r.method == 'GET') {
        return CompanionReply(
          200,
          '{"profile":{"checkin_consent":$consent,"coach_available":true'
          '${held == null ? '' : ',"other_sports_to_coach":$held'}}}',
        );
      }
      return plain.defaultReply(r);
    };
    secrets = MemorySecretStore();
    ctl = make();
  });

  Future<void> start() async {
    await enrolNow(ctl);
    await ctl.fetchMe();
  }

  test('not offered by an older server, nor without the coach', () async {
    held = null;
    await start();
    expect(ctl.otherSportsToCoach, isNull);
    held = false;
    consent = 2;
    await ctl.fetchMe();
    expect(ctl.otherSportsToCoach, isNull);
    consent = 3;
    await ctl.fetchMe();
    expect(ctl.otherSportsToCoach, isFalse);
  });

  test('on counts only when the server holds it', () async {
    await start();
    allowed = false;
    expect(await ctl.setOtherSports(true), isFalse);
    expect(ctl.otherSportsToCoach, isFalse);
    expect(ctl.problem, contains('still off'));
    allowed = true;
    expect(await ctl.setOtherSports(true), isTrue);
    expect(ctl.otherSportsToCoach, isTrue);
    expect(ctl.problem, isNull);
  });

  test('no network: stays off and says so', () async {
    await start();
    http.offline = true;
    expect(await ctl.setOtherSports(true), isFalse);
    expect(ctl.otherSportsToCoach, isFalse);
    expect(ctl.problem, contains('Not turned on'));
  });

  test('off without a network is off here, and told later', () async {
    await start();
    await ctl.setOtherSports(true);
    http.offline = true;
    await ctl.setOtherSports(false);
    expect(ctl.otherSportsToCoach, isFalse);
    expect(ctl.problem, contains('Off on your phone'));
    expect(held, isTrue);
    http.offline = false;
    // The server still says on until it is told.
    await ctl.fetchMe();
    expect(ctl.otherSportsToCoach, isFalse);
    final again = make();
    await again.load();
    expect(held, isFalse);
    expect(
      secrets.values.containsKey(CompanionController.otherSportsForgetName),
      isFalse,
    );
  });

  bool put(CompanionRequest r) => r.uri.path == '/v1/me/settings';

  test('a yes whose answer is lost is taken back', () async {
    await start();
    // The server took it, then the line dropped.
    http.answer = (r) async {
      if (put(r)) {
        http.offline = true;
        throw const CompanionNetworkError();
      }
    };
    expect(await ctl.setOtherSports(true), isFalse);
    expect(held, isTrue);
    expect(ctl.otherSportsToCoach, isFalse);
    http
      ..answer = null
      ..offline = false;
    await make().load();
    expect(held, isFalse);
  });

  test('a yes that cannot be read back is taken back at once', () async {
    await start();
    final plain = http.handler!;
    http.handler = (r) => r.uri.path == '/v1/me' && r.method == 'GET'
        ? const CompanionReply(503)
        : plain(r);
    expect(await ctl.setOtherSports(true), isFalse);
    expect(held, isFalse);
    expect(ctl.otherSportsToCoach, isFalse);
  });

  test('a yes the profile says nothing about is taken back', () async {
    await start();
    final plain = http.handler!;
    http.handler = (r) => r.uri.path == '/v1/me' && r.method == 'GET'
        ? const CompanionReply(200, '{"profile":{"checkin_consent":3}}')
        : plain(r);
    expect(await ctl.setOtherSports(true), isFalse);
    expect(held, isFalse);
  });

  test('the overlay going off beats a yes on its way', () async {
    await start();
    final slow = Completer<void>();
    http.answer = (r) async {
      if (r.uri.path == '/v1/me' && r.method == 'GET') await slow.future;
    };
    final on = ctl.setOtherSports(true);
    await pumpEventQueue();
    ctl.sportsWentOff();
    slow.complete();
    expect(await on, isFalse);
    expect(ctl.otherSportsToCoach, isFalse);
  });

  test('a late off never wipes a newer yes', () async {
    await start();
    await ctl.setOtherSports(true);
    final slow = Completer<void>();
    http.answer = (r) async {
      if (put(r) && http.bodyOf(r)['other_sports'] == false) await slow.future;
    };
    final off = ctl.setOtherSports(false);
    await pumpEventQueue();
    final on = ctl.setOtherSports(true);
    await pumpEventQueue();
    expect(held, isFalse); // the yes waits for its turn
    slow.complete();
    await off;
    expect(await on, isTrue);
    expect([held, ctl.otherSportsToCoach], [true, true]);
    expect(
      secrets.values.containsKey(CompanionController.otherSportsForgetName),
      isFalse,
    );
  });

  test('an off while the yes is on its way wins', () async {
    await start();
    final slow = Completer<void>();
    http.answer = (r) async {
      if (put(r) && http.bodyOf(r)['other_sports'] == true) await slow.future;
    };
    final on = ctl.setOtherSports(true);
    await pumpEventQueue();
    final off = ctl.setOtherSports(false);
    slow.complete();
    expect(await on, isFalse);
    await off;
    expect([held, ctl.otherSportsToCoach], [false, false]);
  });

  test('a profile read from before the off says nothing about it', () async {
    await start();
    await ctl.setOtherSports(true);
    final slow = Completer<void>();
    http.answer = (r) async {
      if (r.uri.path == '/v1/me' && r.method == 'GET') await slow.future;
    };
    final read = ctl.fetchMe();
    await pumpEventQueue();
    await ctl.setOtherSports(false);
    slow.complete();
    await read;
    expect([held, ctl.otherSportsToCoach], [false, false]);
  });

  test('storage full: an off is still sent, a yes is not', () async {
    secrets = _FullStore();
    ctl = make();
    await start();
    expect(await ctl.setOtherSports(true), isFalse);
    expect(held, isFalse);
    expect(http.requests.where(put), isEmpty);
    held = true;
    await ctl.fetchMe();
    expect(ctl.otherSportsToCoach, isTrue);
    await ctl.setOtherSports(false);
    expect([held, ctl.otherSportsToCoach], [false, false]);
  });

  test(
    'storage full: a refused yes does not forget an off not yet sent',
    () async {
      secrets = _FullStore();
      ctl = make();
      held = true;
      await start();
      expect(ctl.otherSportsToCoach, isTrue);
      http.offline = true;
      await ctl.setOtherSports(false);
      expect(held, isTrue, reason: 'not sent');
      expect(await ctl.setOtherSports(true), isFalse);
      expect(ctl.otherSportsToCoach, isFalse);
      http.offline = false;
      await ctl.syncOtherSports();
      expect(held, isFalse);
      expect(ctl.otherSportsToCoach, isFalse);
    },
  );

  test('the server turned it off by itself: the phone follows', () async {
    await start();
    await ctl.setOtherSports(true);
    held = false;
    await ctl.fetchMe();
    expect(ctl.otherSportsToCoach, isFalse);
  });

  test('turning the coach off takes the yes along', () async {
    await start();
    await ctl.setOtherSports(true);
    await ctl.turnOffCoach();
    expect(ctl.otherSportsToCoach, isNull);
    await ctl.reviewCoach();
    await ctl.acceptCoach();
    expect(ctl.otherSportsToCoach, isFalse);
  });

  testWidgets('no daily check-in: nothing to turn on, but on can go off', (
    tester,
  ) async {
    await tester.runAsync(start);
    Future<void> show(bool overlayOn) async {
      await pumpApp(
        tester,
        fakeServices(companion: ctl),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: ctl,
              builder: (_, _) =>
                  CompanionCoachSettings(controller: ctl, overlayOn: overlayOn),
            ),
          ),
        ),
      );
      await pumpTimes(tester, 3);
    }

    final sw = find.byKey(const ValueKey('companion-sports-switch'));
    await show(false);
    expect(sw, findsNothing);
    await show(true);
    expect(sw, findsOneWidget);
    expect(find.text(kCompanionSportsBlurb), findsOneWidget);
    await tester.ensureVisible(sw);
    await tester.tap(sw);
    await pumpTimes(tester, 6);
    expect(held, isTrue);
  });

  testWidgets('on without the daily check-in still shows, to turn off', (
    tester,
  ) async {
    held = true;
    await tester.runAsync(start);
    await pumpApp(
      tester,
      fakeServices(companion: ctl),
      home: const CompanionScreen(),
    );
    await pumpTimes(tester, 6);
    final sw = find.byKey(const ValueKey('companion-sports-switch'));
    await tester.scrollUntilVisible(
      sw,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Coach may use my other sports'), findsOneWidget);
    await tester.ensureVisible(sw);
    await pumpTimes(tester, 2);
    await tester.tap(sw);
    await pumpTimes(tester, 6);
    expect(held, isFalse);
  });
}
