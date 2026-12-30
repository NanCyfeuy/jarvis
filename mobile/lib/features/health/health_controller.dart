import '../../core/l10n.dart';
import '../../core/models/health_models.dart';
import '../../core/network/server_page.dart';

class HealthController extends ServerPage<HealthLog> {
  HealthController({required super.apiClient, super.clock});

  static const _path = '/api/v1/health-log';

  /// Glasses that were touched and are not stored yet.
  int _pendingGlasses = 0;

  /// What the server said after the last glass. Null uses what was loaded.
  int? _storedGlasses;

  /// One glass after the other, so that quick touches all count.
  Future<bool> _glasses = Future.value(true);

  int get glasses => (_storedGlasses ?? data?.glasses ?? 0) + _pendingGlasses;

  @override
  Future<HealthLog> fetch() async {
    final log = HealthLog.fromJson(
      await apiClient.getJson(_path) as Map<String, dynamic>,
    );
    _storedGlasses = null;
    return log;
  }

  @override
  DateTime dayOfUser(HealthLog data) => data.today;

  /// Adds a glass, or takes one off with -1. False when that failed.
  Future<bool> addWater(int change) {
    if (glasses + change < 0) {
      return Future.value(true);
    }
    _pendingGlasses += change;
    notifyListeners();
    return _glasses = _glasses.then((_) => _storeWater(change));
  }

  Future<bool> _storeWater(int change) async {
    final day = today;
    final isStored = await write(() async {
      await apiClient.postJson(
        '$_path/water',
        body: {'change': change, 'day': dateOnly(day)},
      );
      _pendingGlasses -= change;
      _storedGlasses = (_storedGlasses ?? data?.glasses ?? 0) + change;
    });
    if (!isStored) {
      _pendingGlasses -= change;
      notifyListeners();
    }
    return isStored;
  }

  Future<bool> saveSleep(DateTime day, String start, String end) => write(
    () => apiClient.putJson(
      '$_path/sleep/${dateOnly(day)}',
      body: {'start': start, 'end': end},
    ),
  );

  Future<bool> saveWeight(DateTime day, double kg) => write(
    () => apiClient.putJson('$_path/weight/${dateOnly(day)}', body: {'kg': kg}),
  );

  Future<bool> removeSleep(DateTime day) =>
      write(() => apiClient.delete('$_path/sleep/${dateOnly(day)}'));

  Future<bool> removeWeight(DateTime day) =>
      write(() => apiClient.delete('$_path/weight/${dateOnly(day)}'));

  Future<bool> saveWaterGoal(int glasses) =>
      _saveSettings({'water_goal': glasses});

  Future<bool> saveWeightTarget(double? kg) =>
      _saveSettings({'weight_target': kg});

  Future<bool> _saveSettings(Map<String, dynamic> fields) =>
      write(() => apiClient.patchJson('$_path/settings', body: fields));
}
