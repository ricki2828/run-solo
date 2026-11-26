import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Gym Supreme is a public repo and copies this package in P2: nothing in it
/// may know a URL, a secret or a host app.
void main() {
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('lib/ has files to check', () => expect(files, isNotEmpty));

  test('imports are only flutter, meta, collection and itself', () {
    final bad = <String>[];
    final re = RegExp(
      r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    for (final f in files) {
      for (final m in re.allMatches(f.readAsStringSync())) {
        final u = m[1]!;
        final ok =
            u.startsWith('dart:') ||
            u.startsWith('package:flutter/') ||
            u.startsWith('package:meta/') ||
            u.startsWith('package:collection/') ||
            u.startsWith('package:supreme_overlay/') ||
            !u.contains(':');
        if (!ok) bad.add('${f.path}: $u');
      }
    }
    expect(bad, isEmpty);
  });

  test('no run_engine, run_solo, URL or secret in lib/', () {
    final bad = <String>[];
    final needles = [
      RegExp('run_engine'),
      RegExp('run_solo'),
      RegExp('https?://'),
      RegExp(r'api[_-]?key', caseSensitive: false),
      RegExp('Hyrox', caseSensitive: false),
    ];
    for (final f in files) {
      final s = f.readAsStringSync();
      for (final n in needles) {
        if (n.hasMatch(s)) bad.add('${f.path}: ${n.pattern}');
      }
    }
    expect(bad, isEmpty);
  });

  test('pubspec depends only on flutter, meta and collection', () {
    final s = File('pubspec.yaml').readAsStringSync();
    final deps = s.split('dev_dependencies:').first.split('dependencies:').last;
    final names = RegExp(
      r'^  ([a-z_]+):',
      multiLine: true,
    ).allMatches(deps).map((m) => m[1]).toSet();
    expect(names, {'flutter', 'meta', 'collection'});
  });
}
