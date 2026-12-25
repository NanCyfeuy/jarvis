import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';

void main() {
  FinanceController controllerFor(
    Future<http.Response> Function(http.Request request) answer,
  ) {
    final controller = FinanceController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        ),
        httpClient: MockClient(answer),
      ),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  test('wallets and categories are requested at the same time', () async {
    final asked = <String>[];
    final answer = Completer<http.Response>();
    final controller = controllerFor((request) {
      asked.add(request.url.path);
      return answer.future;
    });

    final load = controller.load();
    await pumpEventQueue();
    expect(asked, [
      '/api/v1/finance/wallets',
      '/api/v1/finance/categories',
    ]);

    answer.complete(http.Response('{}', 200));
    await load;
    expect(controller.isLoading, isFalse);
    expect(controller.hasLoaded, isTrue);
    expect(controller.errorMessage, isNull);
  });

  test('the wallet failure is told before the category failure', () async {
    final controller = controllerFor((request) async {
      final part = request.url.pathSegments.last;
      if (part == 'wallets') {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return http.Response(
        '{"error": {"code": "BROKEN", "message": "No $part"}}',
        500,
      );
    });

    await controller.load();
    expect(controller.errorMessage, 'No wallets');
  });
}
