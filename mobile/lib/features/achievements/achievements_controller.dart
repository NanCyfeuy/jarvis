import 'package:flutter/foundation.dart';

import '../../core/models/achievements.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

class AchievementsController extends ChangeNotifier {
  AchievementsController({required JarvisApiClient apiClient})
    : _apiClient = apiClient;

  final JarvisApiClient _apiClient;

  Achievements? _achievements;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Null until the first answer of the server.
  Achievements? get achievements => _achievements;
  String? get errorMessage => _errorMessage;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    Achievements? achievements;
    String? errorMessage;
    try {
      achievements = Achievements.fromJson(
        await _apiClient.getJson('/api/v1/achievements')
            as Map<String, dynamic>,
      );
    } catch (error) {
      errorMessage = error is ApiException ? error.message : error.toString();
    }
    if (loadNumber == _latestLoad) {
      _achievements = achievements ?? _achievements;
      _errorMessage = errorMessage;
      _notify();
    }
  }
}
