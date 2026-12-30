import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/shared/widgets/display_scale.dart';

void main() {
  testWidgets('a smaller size shows more of a page, up to its edges', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 90);
    addTearDown(tester.view.reset);
    var touched = 0;
    late MediaQueryData media;
    Widget app(double scale) => MaterialApp(
      builder: (context, child) => DisplayScale(scale: scale, child: child!),
      home: Builder(
        builder: (context) {
          media = MediaQuery.of(context);
          return Align(
            alignment: Alignment.bottomRight,
            child: GestureDetector(
              key: const Key('corner'),
              behavior: HitTestBehavior.opaque,
              onTap: () => touched++,
              child: const SizedBox(width: 40, height: 40),
            ),
          );
        },
      ),
    );

    for (final size in DisplaySize.values) {
      await tester.pumpWidget(app(size.scale));
      expect(media.size.width, closeTo(360 / size.scale, 0.01));
      expect(media.padding.top, closeTo(30 / size.scale, 0.01));
      final corner = tester.getRect(find.byKey(const Key('corner')));
      expect(corner.right, closeTo(360, 0.01));
      expect(corner.bottom, closeTo(800, 0.01));
      expect(corner.width, closeTo(40 * size.scale, 0.01));
      await tester.tapAt(const Offset(357, 797));
    }
    expect(touched, DisplaySize.values.length);
  });

  test('the chosen size is kept', () async {
    final storage = MemoryTokenStorage();
    AuthController open() => AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient((_) async => http.Response('{}', 503)),
      ),
      storage: storage,
    );
    final first = open();
    addTearDown(first.dispose);
    expect(first.displaySize, DisplaySize.medium);
    first.setDisplaySize(DisplaySize.small);
    final second = open();
    addTearDown(second.dispose);
    await second.bootstrap();
    expect(second.displaySize, DisplaySize.small);
  });
}
