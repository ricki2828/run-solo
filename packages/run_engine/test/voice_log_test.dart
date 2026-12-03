import 'dart:convert';

import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

import 'helpers.dart';

/// The recorder's `voice` rows must reach a shared export: they are the only
/// way to diagnose a silent run after the journal is gone.
void main() {
  const rows = [
    [1000, 'km:1', 'spoken'],
    [2000, 'rep:2', 'toned:stale'],
    [3000, 'briefing', 'cut:step'],
    [4000, 'rep:3', 'unconfirmed:speaking'],
  ];

  RunFile withVoice() {
    final json = runWithPaces([300, 300, 300, 300]).toJson();
    return RunFile.fromJson(
      jsonDecode(jsonEncode({...json, 'schema': 10, 'voice': rows}))
          as Map<String, Object?>,
    );
  }

  test('the four outcomes are in the exported file and import again', () async {
    final text = await RunExportCodec.encode(
      Stream.value(RunBundle(run: withVoice())),
      exportedAt: fixedNow,
    ).join();
    for (final row in rows) {
      expect(text, contains(jsonEncode(row)));
    }
    expect(text, contains('"schema":10'));
    final back = RunExportCodec.decode(text).single.run;
    expect([for (final v in back.voice) v.toJson()], rows);
    expect(back.copyWith(mode: RunMode.free).voice, hasLength(4));
  });

  test('a run without voice rows writes no key', () {
    final run = runWithPaces([300, 300, 300, 300]);
    expect(run.toJson().containsKey('voice'), isFalse);
    expect(run.writeSchema, RunFile.phoneSchema);
  });

  test('voice rows under an older schema are refused', () {
    final json = {...withVoice().toJson(), 'schema': 7};
    expect(
      () => RunFile.fromJson(json),
      throwsA(isA<RunFileFormatException>()),
    );
  });

  test('a malformed row is refused', () {
    final json = {
      ...runWithPaces([300, 300, 300, 300]).toJson(),
      'schema': 10,
      'voice': [
        [1000, 'km:1'],
      ],
    };
    expect(
      () => RunFile.fromJson(json),
      throwsA(isA<RunFileFormatException>()),
    );
  });
}
