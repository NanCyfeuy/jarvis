import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/main.dart';

void main() {
  tearDown(() => appLanguage.value = AppLanguage.en);

  testWidgets('the menu has five entries and follows the chosen language', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    );
    final auth = AuthController(
      storage: storage,
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient(
          (request) async => http.Response(
            request.url.path.endsWith('/auth/me')
                ? '{"id": "u", "email": "a@b.c", "username": "a", '
                      '"role": "owner", "is_active": true}'
                : '{"items": [], "total": 0}',
            200,
          ),
        ),
      ),
    );
    await tester.pumpWidget(JarvisApp(authController: auth));
    await tester.pumpAndSettle();

    List<String> labels() => [
      for (final entry in tester.widgetList<NavigationDestination>(
        find.byType(NavigationDestination),
      ))
        entry.label,
    ];
    expect(labels(), ['Today', 'Plan', 'JARVIS', 'Habits', 'Money']);

    await tester.tap(find.byKey(const Key('home_open_settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_language')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choice_id')));
    await tester.pumpAndSettle();
    expect(find.text('Pengaturan'), findsOneWidget);
    expect(await storage.readAppLanguage(), 'id');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(labels(), ['Hari ini', 'Rencana', 'JARVIS', 'Kebiasaan', 'Keuangan']);
    expect(tester.takeException(), isNull);
  });
}
