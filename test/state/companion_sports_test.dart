import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/screens/companion_screen.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/state/intervals_icu.dart';

import '../helpers.dart';
import 'companion_test.dart' show FakeCompanionHttp, enrolNow;

/// "Coach may use my other sports": the server holds the answer.
void main() {
  late FakeCompanionHttp http;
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
    http = FakeCompanionHttp();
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
    expect(ctl.problem, contains('No network'));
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

  testWidgets('the switch sits under the coach chat, off at first', (
    tester,
  ) async {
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
    expect(find.text(kCompanionSportsBlurb), findsOneWidget);
    await tester.ensureVisible(sw);
    await pumpTimes(tester, 2);
    await tester.tap(sw);
    await pumpTimes(tester, 6);
    expect(held, isTrue);
  });
}
