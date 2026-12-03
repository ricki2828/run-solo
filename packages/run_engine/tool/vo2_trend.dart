// What the VO2 trend would have said each week over an exported history
// (backtest only; nothing in the app reads it).
//
//   dart run tool/vo2_trend.dart <export file> --max-hr N [--now YYYY-MM-DD]
//
// <export file> is the app's Settings > "Move all runs (one file)", gzipped or
// not. Prints plain text; writes nothing.
import 'dart:convert';
import 'dart:io';

import 'package:run_engine/run_engine.dart';

String? _str(List<String> args, String name) {
  final i = args.indexOf(name);
  return i < 0 || i + 1 >= args.length ? null : args[i + 1];
}

Future<void> main(List<String> args) async {
  final maxHr = int.tryParse(_str(args, '--max-hr') ?? '');
  if (args.isEmpty || args.first.startsWith('--') || maxHr == null) {
    stderr.writeln(
      'usage: vo2_trend.dart <export file> --max-hr N [--now YYYY-MM-DD]',
    );
    exit(64);
  }
  if (maxHr < 100 || maxHr > 230) {
    stderr.writeln('--max-hr must be 100 to 230');
    exit(64);
  }
  final file = File(args.first);
  final head = await file.openRead(0, 2).expand((b) => b).toList();
  final gz = head.length == 2 && head[0] == 0x1f && head[1] == 0x8b;
  final lines = (gz ? file.openRead().transform(gzip.decoder) : file.openRead())
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  var skipped = 0;
  final bundles = await RunExportCodec.readAny(
    lines,
    onSkipped: (_) => skipped++,
  ).toList();
  if (skipped > 0) stderr.writeln('$skipped runs could not be read');
  final now = DateTime.tryParse(_str(args, '--now') ?? '') ?? DateTime.now();
  stdout.write(Vo2Backtest.of(bundles, maxHr: maxHr, now: now).report());
}
