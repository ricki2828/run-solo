@Tags(['frames'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';
import 'support/scenes.dart';

/// Writes the gallery's frames: each scene in 33 ms steps to
/// build/kit_frames/NAME/NNN.png, 400 x 860 at 2x. Only with KIT_FRAMES=1.
void main() {
  final skip = Platform.environment['KIT_FRAMES'] != '1';
  const step = 33;
  const frame = ValueKey('frame');

  for (final scene in scenes) {
    testWidgets('frames: ${scene.name}', skip: skip, (tester) async {
      await loadAppFonts();
      setView(tester, const Size(400, 860));
      final semantics = tester.ensureSemantics();
      final sink = SupremeHaptics.sink;
      SupremeHaptics.sink = SupremeHaptics.silent;
      final dir = Directory('build/kit_frames/${scene.name}');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);

      var beat = 0;
      var count = 0;
      for (var t = 0; t <= scene.length; t += step) {
        while (beat < scene.beats.length && scene.beats[beat].at <= t) {
          final tap = scene.beats[beat].tap;
          if (tap != null) await tester.tap(tapTarget(tap));
          beat++;
        }
        await tester.pumpWidget(
          RepaintBoundary(
            key: frame,
            child: host(scene.build(beat), width: 400),
          ),
          duration: Duration(milliseconds: t == 0 ? 0 : step),
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final name = (count++).toString().padLeft(3, '0');
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File('${dir.path}/$name.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      expect(beat, scene.beats.length, reason: 'a beat never happened');
      expect(count, greaterThan(30));
      await tester.pumpAndSettle();
      SupremeHaptics.sink = sink;
      semantics.dispose();
    });
  }
}
