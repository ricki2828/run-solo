import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/version.dart';

void main() {
  test('kAppVersion matches pubspec.yaml (the full intro keys on it)', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(kAppVersion, line.substring('version:'.length).trim());
  });

  test('the About line shows the version and a short build sha', () {
    expect(versionLabel('1.2.0+7', 'abcdef0123456789'), '1.2.0+7 (abcdef0)');
    expect(versionLabel('1.2.0+7', 'dev'), '1.2.0+7 (dev)');
  });
}
