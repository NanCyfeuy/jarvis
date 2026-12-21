import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class TokenStorage {
  Future<String?> readServerUrl();

  Future<void> writeServerUrl(String url);

  Future<String?> readAccessToken();

  Future<String?> readRefreshToken();

  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  });

  Future<void> clearTokens();

  Future<void> clearAll();

  Future<String?> readThemeMode();

  Future<void> writeThemeMode(String mode);

  Future<String?> readLastBriefingNotifiedDate();

  Future<void> writeLastBriefingNotifiedDate(String dateIso);
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const String _serverUrlKey = 'jarvis_server_url';
  static const String _accessTokenKey = 'jarvis_access_token';
  static const String _refreshTokenKey = 'jarvis_refresh_token';
  static const String _themeModeKey = 'jarvis_theme_mode';
  static const String _lastBriefingNotifiedDateKey =
      'jarvis_last_briefing_notified_date';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readServerUrl() => _storage.read(key: _serverUrlKey);

  @override
  Future<void> writeServerUrl(String url) =>
      _storage.write(key: _serverUrlKey, value: url);

  @override
  Future<String?> readAccessToken() => _storage.read(key: _accessTokenKey);

  @override
  Future<String?> readRefreshToken() => _storage.read(key: _refreshTokenKey);

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await _storage.write(key: _accessTokenKey, value: accessToken);
    await _storage.write(key: _refreshTokenKey, value: refreshToken);
  }

  @override
  Future<void> clearTokens() async {
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _lastBriefingNotifiedDateKey);
  }

  @override
  Future<void> clearAll() async {
    await _storage.delete(key: _serverUrlKey);
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _themeModeKey);
    await _storage.delete(key: _lastBriefingNotifiedDateKey);
  }

  @override
  Future<String?> readThemeMode() => _storage.read(key: _themeModeKey);

  @override
  Future<void> writeThemeMode(String mode) =>
      _storage.write(key: _themeModeKey, value: mode);

  @override
  Future<String?> readLastBriefingNotifiedDate() =>
      _storage.read(key: _lastBriefingNotifiedDateKey);

  @override
  Future<void> writeLastBriefingNotifiedDate(String dateIso) =>
      _storage.write(key: _lastBriefingNotifiedDateKey, value: dateIso);
}

class MemoryTokenStorage implements TokenStorage {
  MemoryTokenStorage({
    String? initialServerUrl,
    String? initialAccessToken,
    String? initialRefreshToken,
    String? initialThemeMode,
    String? initialLastBriefingNotifiedDate,
  })  : _serverUrl = initialServerUrl,
        _accessToken = initialAccessToken,
        _refreshToken = initialRefreshToken,
        _themeMode = initialThemeMode,
        _lastBriefingNotifiedDate = initialLastBriefingNotifiedDate;

  String? _serverUrl;
  String? _accessToken;
  String? _refreshToken;
  String? _themeMode;
  String? _lastBriefingNotifiedDate;

  @override
  Future<String?> readServerUrl() async => _serverUrl;

  @override
  Future<void> writeServerUrl(String url) async {
    _serverUrl = url;
  }

  @override
  Future<String?> readAccessToken() async => _accessToken;

  @override
  Future<String?> readRefreshToken() async => _refreshToken;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
  }

  @override
  Future<void> clearTokens() async {
    _accessToken = null;
    _refreshToken = null;
    _lastBriefingNotifiedDate = null;
  }

  @override
  Future<void> clearAll() async {
    _serverUrl = null;
    _accessToken = null;
    _refreshToken = null;
    _themeMode = null;
    _lastBriefingNotifiedDate = null;
  }

  @override
  Future<String?> readThemeMode() async => _themeMode;

  @override
  Future<void> writeThemeMode(String mode) async {
    _themeMode = mode;
  }

  @override
  Future<String?> readLastBriefingNotifiedDate() async =>
      _lastBriefingNotifiedDate;

  @override
  Future<void> writeLastBriefingNotifiedDate(String dateIso) async {
    _lastBriefingNotifiedDate = dateIso;
  }
}
