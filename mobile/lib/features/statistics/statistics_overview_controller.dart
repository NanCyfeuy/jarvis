import 'package:flutter/foundation.dart';

import '../../core/models/statistics.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

class StatisticsOverviewController extends ChangeNotifier {
  StatisticsOverviewController({required JarvisApiClient apiClient})
    : _apiClient = apiClient;

  final JarvisApiClient _apiClient;

  StatisticsPeriod _period = StatisticsPeriod.month;
  Statistics? _statistics;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  StatisticsPeriod get period => _period;

  /// Those of [period], or null until they are there.
  Statistics? get statistics => _statistics;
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

  Future<void> showPeriod(StatisticsPeriod period) async {
    if (period == _period) {
      return;
    }
    _period = period;
    _statistics = null;
    _errorMessage = null;
    _notify();
    await load();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    Statistics? statistics;
    String? errorMessage;
    try {
      statistics = Statistics.fromJson(
        await _apiClient.getJson(
              '/api/v1/statistics',
              queryParameters: {'period': _period.name},
            )
            as Map<String, dynamic>,
      );
    } catch (error) {
      errorMessage = error is ApiException ? error.message : error.toString();
    }
    if (loadNumber == _latestLoad) {
      _statistics = statistics ?? _statistics;
      _errorMessage = errorMessage;
      _notify();
    }
  }
}
