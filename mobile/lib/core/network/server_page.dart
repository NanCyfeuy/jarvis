import 'package:flutter/foundation.dart';

import '../l10n.dart';
import 'api_models.dart';
import 'jarvis_api_client.dart';

/// What one page shows of the server, and the changes that are made on it.
abstract class ServerPage<T extends Object> extends ChangeNotifier {
  ServerPage({required this.apiClient, DateTime Function()? clock})
    : clock = clock ?? DateTime.now;

  @protected
  final JarvisApiClient apiClient;
  @protected
  final DateTime Function() clock;

  T? _data;

  /// How many days the zone of the user is ahead of that of the phone.
  int _daysAhead = 0;
  bool _isSaving = false;
  bool _isLoading = false;
  String? _loadError;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _isDisposed = false;

  /// Reads what the page shows.
  @protected
  Future<T> fetch();

  /// The day in the zone of the user, as [data] says it.
  @protected
  DateTime dayOfUser(T data);

  /// After every change that was stored.
  @protected
  void onChanged() {}

  /// Null until the server answered once.
  T? get data => _data;

  /// The day of the user, also when midnight passed since the last load.
  DateTime get today {
    final now = clock();
    return DateTime(now.year, now.month, now.day + _daysAhead);
  }

  bool get isSaving => _isSaving;
  bool get isLoading => _isLoading;

  /// Why the page is not up to date.
  String? get loadError => _loadError;

  /// Why the last change was not stored.
  String? get errorMessage => _errorMessage;

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    _isLoading = true;
    try {
      final data = await fetch();
      if (loadNumber == _latestLoad) {
        _data = data;
        _daysAhead = daysBetween(clock(), dayOfUser(data));
        _loadError = null;
      }
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _loadError = _describe(error);
      }
    }
    if (loadNumber == _latestLoad) {
      _isLoading = false;
    }
    _notify();
  }

  /// Loads again what was loaded before.
  void reload() {
    if (_data != null) {
      load();
    }
  }

  static String _describe(Object error) =>
      error is ApiException ? error.message : error.toString();

  /// False with [errorMessage] when that failed, and while another change is
  /// on its way.
  @protected
  Future<bool> write(Future<void> Function() request) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _notify();
    try {
      await request();
      await load();
      onChanged();
      return true;
    } catch (error) {
      _errorMessage = _describe(error);
      return false;
    } finally {
      _isSaving = false;
      _notify();
    }
  }
}
