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

  /// Why the last change of a goal failed.
  String? get goalError => _goalError;
  String? _goalError;
  bool _isSaving = false;
  bool get isSaving => _isSaving;

  /// The habits that a goal can count, by their IDs.
  Future<Map<String, String>> habitChoices() async {
    try {
      final decoded =
          await _apiClient.getJson('/api/v1/habits') as Map<String, dynamic>;
      return {
        for (final item in (decoded['items'] as List? ?? const []))
          '${(item as Map)['id']}': '${item['name']}',
      };
    } catch (_) {
      return const {};
    }
  }

  /// Adds a goal, or changes that of [id].
  Future<bool> saveGoal(Map<String, dynamic> body, {String? id}) => _change(
    () => id == null
        ? _apiClient.postJson(_goalsPath, body: body)
        : _apiClient.patchJson('$_goalsPath/$id', body: body),
  );

  Future<bool> removeGoal(String id) =>
      _change(() => _apiClient.delete('$_goalsPath/$id'));

  Future<bool> _change(Future<dynamic> Function() send) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _goalError = null;
    _notify();
    try {
      await send();
    } catch (error) {
      _goalError = error is ApiException ? error.message : error.toString();
    }
    final succeeded = _goalError == null;
    if (succeeded) {
      await load();
    }
    _isSaving = false;
    _notify();
    return succeeded;
  }

  static const _goalsPath = '/api/v1/achievements/goals';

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
