import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Icons, timings and buzzes come from packages/supreme_kit (and timings from
/// lib/theme). These are what was left by hand on 22 Dec 2026. A count may
/// fall, never rise: use a LaneIcon, a named duration or SupremeHaptics. When
/// one falls, lower its number here.
const _left = {
  'stock icons (Icons.)': (r'\bIcons\.', _icons),
  'old glyphs (SupremeGlyph.)': (r'\bSupremeGlyph\.', _glyphs),
  'raw Duration(milliseconds:)': (r'\bDuration\(\s*milliseconds:', _times),
  'raw HapticFeedback.': (r'\bHapticFeedback\.', _buzzes),
};
const _icons = 8;
const _glyphs = 6;
const _times = 76;
const _buzzes = 19;

/// The named durations, and the old glyphs' own file.
bool _exempt(String path) =>
    path.startsWith('lib/theme/') || path == 'lib/widgets/supreme_icon.dart';

/// [source] without its comment lines.
String _code(String source) =>
    source.split('\n').where((l) => !l.trimLeft().startsWith('//')).join('\n');

void main() {
  final files = {
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart') && !_exempt(f.path))
        f.path: _code(f.readAsStringSync()),
  };

  test('lib is there to count', () {
    expect(files.length, greaterThan(100));
  });

  for (final MapEntry(key: name, value: (pattern, most)) in _left.entries) {
    test('$name: no more than $most', () {
      final where = {
        for (final MapEntry(key: path, value: code) in files.entries)
          if (RegExp(pattern).allMatches(code).length case final n when n > 0)
            path: n,
      };
      final count = where.values.fold(0, (a, b) => a + b);
      expect(count, lessThanOrEqualTo(most), reason: '$name by file: $where');
    });
  }
}
