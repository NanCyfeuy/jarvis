import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/faces.dart';

void main() {
  test('every face is drawn, stays in its square and differs', () async {
    const side = 72;
    final drawn = <JarvisFace, Uint8List>{};
    for (final face in JarvisFace.values) {
      final recorder = ui.PictureRecorder();
      face.paint(Canvas(recorder), side.toDouble());
      final image = await recorder.endRecording().toImage(side, side);
      final pixels = (await image.toByteData())!.buffer.asUint8List();
      image.dispose();
      drawn[face] = pixels;

      var covered = 0;
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          final isInk = pixels[(y * side + x) * 4 + 3] > 0;
          covered += isInk ? 1 : 0;
          if (x < 6 || y < 6 || x >= side - 6 || y >= side - 6) {
            expect(isInk, isFalse, reason: '${face.name} at $x, $y');
          }
        }
      }
      expect(covered, greaterThan(400), reason: face.name);
      for (final shape in face.shapes) {
        final path = parseFacePath(shape.path);
        expect(path.computeMetrics().length, greaterThan(0));
        // The line across the bow tie has the colour of the ground.
        final isGround = shape.color == face.ground;
        final (a, b) = (
          shape.color.computeLuminance() + 0.05,
          face.ground.computeLuminance() + 0.05,
        );
        expect(
          isGround || (a > b ? a / b : b / a) >= 3,
          isTrue,
          reason: '${face.name}: ${shape.path}',
        );
      }
    }
    for (final a in JarvisFace.values) {
      for (final b in JarvisFace.values) {
        if (a != b) {
          expect(drawn[a], isNot(equals(drawn[b])));
        }
      }
    }
  });
}
