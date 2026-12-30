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
  bool _isHidden = false;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Null until the first answer of the server.
  Achievements? get achievements => _achievements;
  String? get errorMessage => _errorMessage;

  /// Whether the user does not want to see the feature between the others.
  bool get isHidden => _isHidden;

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

  Future<void> loadChoice() async {
    _isHidden = await _apiClient.storage.readHideAchievements();
    _notify();
  }

  Future<void> setHidden(bool hide) async {
    _isHidden = hide;
    _notify();
    await _apiClient.storage.writeHideAchievements(hide);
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
