import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/faces.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/auth/auth_gate_screen.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/settings_screen.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';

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

  testWidgets('the chosen face is on the first screens and is kept', (
    tester,
  ) async {
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
    );
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    final auth = AuthController(apiClient: api, storage: storage);
    addTearDown(auth.dispose);
    await auth.bootstrap();
    final profile = ProfileController(apiClient: api);
    addTearDown(profile.dispose);

    Future<void> show(Widget page) async {
      await tester.pumpWidget(
        MaterialApp(theme: JarvisTheme.light(), home: page),
      );
      await tester.pumpAndSettle();
    }

    await show(AuthGateScreen(controller: auth));
    expect(
      tester.widget<JarvisMark>(find.byType(JarvisMark)).face,
      JarvisFace.wink,
    );

    await show(SettingsScreen(controller: profile, authController: auth));
    await tester.ensureVisible(find.byKey(const Key('settings_face')));
    await tester.tap(find.byKey(const Key('settings_face')));
    await tester.pumpAndSettle();
    expect(find.byType(JarvisMark), findsNWidgets(JarvisFace.values.length));
    await tester.tap(find.byKey(const Key('choice_smile')));
    await tester.pumpAndSettle();
    expect(find.text('Smile'), findsOneWidget);

    final later = AuthController(apiClient: api, storage: storage);
    addTearDown(later.dispose);
    await later.bootstrap();
    expect(later.face, JarvisFace.smile);
    await show(AuthGateScreen(controller: later));
    expect(
      tester.widget<JarvisMark>(find.byType(JarvisMark)).face,
      JarvisFace.smile,
    );
  });
}
