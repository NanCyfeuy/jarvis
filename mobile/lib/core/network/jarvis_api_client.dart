import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/l10n.dart';
import '../storage/token_storage.dart';
import 'api_models.dart';
import 'server_messages.dart';
import 'http_client_stub.dart'
    if (dart.library.io) 'http_client_io.dart';
import 'session_lock.dart';
import 'sse_parser.dart';

class DownloadedBytes {
  const DownloadedBytes({
    required this.bytes,
    required this.contentType,
    this.filename,
  });

  final Uint8List bytes;
  final String contentType;
  final String? filename;
}

String normalizeServerUrl(String rawUrl) {
  final trimmed = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(trimmed);
  final validScheme = uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https');
  if (trimmed.isEmpty || !validScheme || uri.host.isEmpty) {
    throw ApiException(
      statusCode: 0,
      code: 'INVALID_URL',
      message: tr('Enter a valid http:// or https:// server URL', 'Isi alamat server yang diawali http:// atau https://'),
    );
  }
  return trimmed;
}

ApiException _networkError(Object error) {
  debugPrint('Request failed: $error');
  return ApiException(
    statusCode: 0,
    code: 'NETWORK_ERROR',
    message: tr('No connection to the server. Check your network and try again.', 'Tidak ada sambungan ke server. Periksa jaringan lalu coba lagi.'),
  );
}

class JarvisApiClient {
  JarvisApiClient({
    required TokenStorage storage,
    http.Client? httpClient,
    VoidCallback? onSessionExpired,
    Duration requestTimeout = const Duration(seconds: 15),
    Duration? startupTimeout,
  })  : _storage = storage,
        _httpClient = httpClient ?? createHttpClient(),
        _ownsHttpClient = httpClient == null,
        _onSessionExpired = onSessionExpired,
        _requestTimeout = requestTimeout,
        _startupTimeout =
            startupTimeout ??
            (requestTimeout < const Duration(seconds: 15)
                ? requestTimeout
                : const Duration(seconds: 65));

  final TokenStorage _storage;

  TokenStorage get storage => _storage;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final VoidCallback? _onSessionExpired;
  final Duration _requestTimeout;
  final Duration _startupTimeout;

  Duration get startupTimeout => _startupTimeout;

  Future<bool>? _refreshInFlight;

  /// The server inside the app answers only requests with this key. It is null
  /// for any other server, which must not learn it.
  String? appKey;

  Map<String, String> get _appKeyHeader => <String, String>{
    'X-Jarvis-App-Key': ?appKey,
  };

  Future<HealthStatus> checkHealth(String serverUrl) async {
    final baseUrl = normalizeServerUrl(serverUrl);
    final response = await _sendRaw(
      method: 'GET',
      uri: _buildUri(baseUrl, '/health'),
      timeout: _startupTimeout,
    );
    final decoded = _expectJsonMap(response);
    return HealthStatus.fromJson(decoded);
  }

  Future<AuthStatus> getAuthStatus(String serverUrl) async {
    final baseUrl = normalizeServerUrl(serverUrl);
    final response = await _sendRaw(
      method: 'GET',
      uri: _buildUri(baseUrl, '/api/v1/auth/status'),
      timeout: _startupTimeout,
    );
    final decoded = _expectJsonMap(response);
    return AuthStatus.fromJson(decoded);
  }

  Future<TokenPair> setupOwner({
    required String serverUrl,
    required String username,
    required String email,
    required String password,
  }) async {
    final baseUrl = normalizeServerUrl(serverUrl);
    final response = await _sendRaw(
      method: 'POST',
      uri: _buildUri(baseUrl, '/api/v1/auth/setup'),
      body: <String, dynamic>{
        'username': username,
        'email': email,
        'password': password,
      },
    );
    final pair = TokenPair.fromJson(_expectJsonMap(response));
    await _persistAuthSession(baseUrl, pair);
    return pair;
  }

  /// Signs the owner of the server inside the app in. A [username] names a new
  /// owner and renames an existing one.
  Future<TokenPair> signInOnDevice({
    required String serverUrl,
    String? username,
  }) async {
    final response = await _sendRaw(
      method: 'POST',
      uri: _buildUri(serverUrl, '/api/v1/auth/on-device'),
      body: <String, dynamic>{'username': ?username},
    );
    final pair = TokenPair.fromJson(_expectJsonMap(response));
    await _persistAuthSession(serverUrl, pair);
    return pair;
  }

  Future<TokenPair> login({
    required String serverUrl,
    required String identifier,
    required String password,
  }) async {
    final baseUrl = normalizeServerUrl(serverUrl);
    final response = await _sendRaw(
      method: 'POST',
      uri: _buildUri(baseUrl, '/api/v1/auth/login'),
      body: <String, dynamic>{
        'identifier': identifier,
        'password': password,
      },
    );
    final pair = TokenPair.fromJson(_expectJsonMap(response));
    await _persistAuthSession(baseUrl, pair);
    return pair;
  }

  Future<TokenPair> register({
    required String serverUrl,
    required String username,
    required String email,
    required String password,
  }) async {
    final baseUrl = normalizeServerUrl(serverUrl);
    final response = await _sendRaw(
      method: 'POST',
      uri: _buildUri(baseUrl, '/api/v1/auth/register'),
      body: <String, dynamic>{
        'username': username,
        'email': email,
        'password': password,
      },
    );
    final pair = TokenPair.fromJson(_expectJsonMap(response));
    await _persistAuthSession(baseUrl, pair);
    return pair;
  }

  /// The server ends every other session and answers with a new token pair.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final response = await _sendAuthenticated(
      method: 'POST',
      path: '/api/v1/auth/password',
      body: <String, dynamic>{
        'current_password': currentPassword,
        'new_password': newPassword,
      },
    );
    final pair = TokenPair.fromJson(_expectJsonMap(response));
    if (pair.accessToken.isEmpty || pair.refreshToken.isEmpty) {
      throw const ApiException(
        statusCode: 0,
        code: 'INVALID_RESPONSE',
        message: 'Expected a token pair from server',
      );
    }
    // A refresh already in flight must not overwrite the new pair afterwards.
    await withSessionLock(() async {
      // No stored refresh token means the user signed out while waiting.
      final stored = await _storage.readRefreshToken();
      if (stored != null && stored.isNotEmpty) {
        await _storage.saveTokens(
          accessToken: pair.accessToken,
          refreshToken: pair.refreshToken,
        );
      }
    });
  }

  Future<dynamic> getJson(
    String path, {
    Map<String, String>? queryParameters,
    Duration? timeout,
  }) async {
    final response = await _sendAuthenticated(
      method: 'GET',
      path: path,
      queryParameters: queryParameters,
      timeout: timeout,
    );
    return _decodeJsonBody(response.body);
  }

  Future<dynamic> postJson(
    String path, {
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    final response = await _sendAuthenticated(
      method: 'POST',
      path: path,
      body: body,
      timeout: timeout,
    );
    return _decodeJsonBody(response.body);
  }

  Future<dynamic> patchJson(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response = await _sendAuthenticated(
      method: 'PATCH',
      path: path,
      body: body,
    );
    return _decodeJsonBody(response.body);
  }

  Future<dynamic> putJson(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response = await _sendAuthenticated(
      method: 'PUT',
      path: path,
      body: body,
    );
    return _decodeJsonBody(response.body);
  }

  /// Returns the decoded answer, or null when it is empty.
  Future<dynamic> delete(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    final response = await _sendAuthenticated(
      method: 'DELETE',
      path: path,
      queryParameters: queryParameters,
    );
    return _decodeJsonBody(response.body);
  }

  Future<DownloadedBytes> getBytes(
    String path, {
    Map<String, String>? queryParameters,
    String accept = '*/*',
    Duration? timeout,
  }) async => _toDownload(
    await _sendAuthenticated(
      method: 'GET',
      path: path,
      queryParameters: queryParameters,
      accept: accept,
      timeout: timeout,
    ),
  );

  /// Asks the server inside the app for an encrypted copy of all data.
  Future<DownloadedBytes> createBackup(String password) async => _toDownload(
    await _sendAuthenticated(
      method: 'POST',
      path: '/api/v1/backup',
      body: <String, dynamic>{'password': password},
      accept: '*/*',
      timeout: _backupTimeout,
    ),
  );

  /// Hands a backup to the server inside the app, which uses it from its next
  /// start on.
  Future<void> restoreBackup({
    required String serverUrl,
    required Uint8List backup,
    required String password,
  }) async {
    final http.Response response;
    try {
      response = await _httpClient
          .post(
            _buildUri(serverUrl, '/api/v1/backup/restore'),
            headers: <String, String>{
              ..._appKeyHeader,
              'Content-Type': 'application/octet-stream',
              'X-Backup-Password': base64Encode(utf8.encode(password)),
            },
            body: backup,
          )
          .timeout(_backupTimeout);
    } catch (e) {
      throw _networkError(e);
    }
    if (response.statusCode >= 400) {
      throw _parseError(response.statusCode, response.body);
    }
  }

  static const Duration _backupTimeout = Duration(minutes: 5);

  DownloadedBytes _toDownload(http.Response response) {
    return DownloadedBytes(
      bytes: response.bodyBytes,
      contentType: response.headers['content-type'] ?? 'application/octet-stream',
      filename: _parseDispositionFilename(
        response.headers['content-disposition'],
      ),
    );
  }

  String? _parseDispositionFilename(String? header) {
    if (header == null || header.isEmpty) {
      return null;
    }
    final quoted = RegExp(
      r'''filename="([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(header);
    if (quoted != null) {
      return quoted.group(1)?.trim();
    }
    final bare = RegExp(
      r'filename=([^;\s]+)',
      caseSensitive: false,
    ).firstMatch(header);
    return bare?.group(1)?.trim();
  }

  Future<UserProfile> getMe() async {
    final decoded = await getJson('/api/v1/auth/me', timeout: _startupTimeout);
    if (decoded is Map<String, dynamic>) {
      return UserProfile.fromJson(decoded);
    }
    throw const ApiException(
      statusCode: 500,
      code: 'INVALID_RESPONSE',
      message: 'Unexpected profile response format',
    );
  }

  Future<void> logout() async {
    try {
      final rawServerUrl = await _storage.readServerUrl();
      final accessToken = await _storage.readAccessToken();
      final refreshToken = await _storage.readRefreshToken();
      if (rawServerUrl != null && rawServerUrl.trim().isNotEmpty) {
        final baseUrl = normalizeServerUrl(rawServerUrl);
        final headers = <String, String>{
          ..._appKeyHeader,
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          if (accessToken != null && accessToken.isNotEmpty)
            'Authorization': 'Bearer $accessToken',
        };
        await _httpClient.post(
          _buildUri(baseUrl, '/api/v1/auth/logout'),
          headers: headers,
          body: jsonEncode(<String, dynamic>{
            if (refreshToken != null && refreshToken.isNotEmpty)
              'refresh_token': refreshToken,
          }),
        ).timeout(_requestTimeout);
      }
    } catch (_) {
      // Best-effort remote revoke; local tokens are always cleared below.
    } finally {
      await _storage.clearTokens();
    }
  }

  Stream<SseEvent> streamChatMessage(
    String conversationId,
    String content, {
    String? messageId,
    List<Map<String, String>> images = const [],
    String? replaces,
  }) async* {
    final baseUrl = await _requireStoredServerUrl();
    final uri = _buildUri(
      baseUrl,
      '/api/v1/conversations/$conversationId/messages',
    );

    String? token;
    Future<http.StreamedResponse> openStream() async {
      token = await _storage.readAccessToken();
      final request = http.Request('POST', uri)
        ..headers.addAll(_appKeyHeader)
        ..headers['Accept'] = 'text/event-stream'
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(<String, dynamic>{
          'content': content,
          'message_id': ?messageId,
          if (images.isNotEmpty) 'images': images,
          'replaces': ?replaces,
        });
      if (token?.isNotEmpty ?? false) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      try {
        return await _httpClient.send(request).timeout(_requestTimeout);
      } on TimeoutException {
        throw ApiException(
          statusCode: 0,
          code: 'REQUEST_TIMEOUT',
          message: tr('Request timed out', 'Server terlalu lama menjawab'),
        );
      } catch (e) {
        throw _networkError(e);
      }
    }

    var response = await openStream();
    if (response.statusCode == 401) {
      final errorBody = await response.stream.bytesToString();
      if (await _refreshTokens(token)) {
        response = await openStream();
      } else {
        _onSessionExpired?.call();
        throw _parseError(401, errorBody);
      }
    }

    if (response.statusCode >= 400) {
      final errorBody = await response.stream.bytesToString();
      throw _parseError(response.statusCode, errorBody);
    }

    yield* parseSseStream(response.stream);
  }

  void close() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  Future<void> _persistAuthSession(String baseUrl, TokenPair pair) =>
      withSessionLock(() async {
        await _storage.writeServerUrl(baseUrl);
        await _storage.saveTokens(
          accessToken: pair.accessToken,
          refreshToken: pair.refreshToken,
        );
      });

  Future<String> _requireStoredServerUrl() async {
    final stored = await _storage.readServerUrl();
    if (stored == null || stored.trim().isEmpty) {
      throw ApiException(
        statusCode: 0,
        code: 'NO_SERVER_URL',
        message: tr('Server URL is not configured', 'Alamat server belum diatur'),
      );
    }
    return normalizeServerUrl(stored);
  }

  Future<http.Response> _sendAuthenticated({
    required String method,
    required String path,
    Map<String, String>? queryParameters,
    Map<String, dynamic>? body,
    String accept = 'application/json',
    Duration? timeout,
  }) async {
    final baseUrl = await _requireStoredServerUrl();
    final uri = _buildUri(baseUrl, path, queryParameters);

    String? accessToken;
    Future<http.Response> attempt() async {
      accessToken = await _storage.readAccessToken();
      return _executeRequest(
        method: method,
        uri: uri,
        accessToken: accessToken,
        body: body,
        accept: accept,
        timeout: timeout,
      );
    }

    var response = await attempt();
    if (response.statusCode == 401) {
      if (await _refreshTokens(accessToken)) {
        response = await attempt();
      } else {
        _onSessionExpired?.call();
        throw _parseError(response.statusCode, response.body);
      }
    }

    if (response.statusCode >= 400) {
      throw _parseError(response.statusCode, response.body);
    }
    return response;
  }

  Future<http.Response> _sendRaw({
    required String method,
    required Uri uri,
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    final response = await _executeRequest(
      method: method,
      uri: uri,
      body: body,
      timeout: timeout,
    );
    if (response.statusCode >= 400) {
      throw _parseError(response.statusCode, response.body);
    }
    return response;
  }

  Future<http.Response> _executeRequest({
    required String method,
    required Uri uri,
    String? accessToken,
    Map<String, dynamic>? body,
    String accept = 'application/json',
    Duration? timeout,
  }) async {
    final headers = <String, String>{
      ..._appKeyHeader,
      'Accept': accept,
      if (body != null) 'Content-Type': 'application/json',
      if (accessToken != null && accessToken.isNotEmpty)
        'Authorization': 'Bearer $accessToken',
    };
    final encodedBody = body != null ? jsonEncode(body) : null;

    try {
      final Future<http.Response> requestFuture;
      switch (method) {
        case 'GET':
          requestFuture = _httpClient.get(uri, headers: headers);
        case 'POST':
          requestFuture = _httpClient.post(
            uri,
            headers: headers,
            body: encodedBody,
          );
        case 'PATCH':
          requestFuture = _httpClient.patch(
            uri,
            headers: headers,
            body: encodedBody,
          );
        case 'PUT':
          requestFuture = _httpClient.put(
            uri,
            headers: headers,
            body: encodedBody,
          );
        case 'DELETE':
          requestFuture = _httpClient.delete(
            uri,
            headers: headers,
            body: encodedBody,
          );
        default:
          throw ApiException(
            statusCode: 0,
            code: 'UNSUPPORTED_METHOD',
            message: 'Unsupported HTTP method: $method',
          );
      }
      return await requestFuture.timeout(timeout ?? _requestTimeout);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(
        statusCode: 0,
        code: 'REQUEST_TIMEOUT',
        message: tr('Request timed out', 'Server terlalu lama menjawab'),
      );
    } catch (e) {
      throw _networkError(e);
    }
  }

  /// Gets a new session after the server refused [rejected]. When that fails,
  /// the user is signed out and the answer is false.
  Future<bool> _refreshTokens(String? rejected) {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }
    final future = withSessionLock(() => _replaceSession(rejected));
    _refreshInFlight = future;
    return future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
  }

  Future<bool> _replaceSession(String? rejected) async {
    // Another part of the app may have done it while this one waited.
    final stored = await _storage.readAccessToken();
    if (stored != null && stored.isNotEmpty && stored != rejected) {
      return true;
    }
    if (await _performRefresh()) {
      return true;
    }
    await _storage.clearTokens();
    return false;
  }

  Future<bool> _performRefresh() async {
    try {
      final rawServerUrl = await _storage.readServerUrl();
      final refreshToken = await _storage.readRefreshToken();
      if (rawServerUrl == null ||
          rawServerUrl.trim().isEmpty ||
          refreshToken == null ||
          refreshToken.isEmpty) {
        return false;
      }
      final baseUrl = normalizeServerUrl(rawServerUrl);
      final response = await _executeRequest(
        method: 'POST',
        uri: _buildUri(baseUrl, '/api/v1/auth/refresh'),
        body: <String, dynamic>{'refresh_token': refreshToken},
        timeout: _startupTimeout,
      );
      if (response.statusCode != 200) {
        return false;
      }
      final decoded = _decodeJsonBody(response.body);
      if (decoded is! Map<String, dynamic>) {
        return false;
      }
      final pair = TokenPair.fromJson(decoded);
      if (pair.accessToken.isEmpty || pair.refreshToken.isEmpty) {
        return false;
      }
      await _storage.saveTokens(
        accessToken: pair.accessToken,
        refreshToken: pair.refreshToken,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Uri _buildUri(
    String baseUrl,
    String path, [
    Map<String, String>? queryParameters,
  ]) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$baseUrl$normalizedPath');
    if (queryParameters == null || queryParameters.isEmpty) {
      return uri;
    }
    return uri.replace(queryParameters: queryParameters);
  }

  Map<String, dynamic> _expectJsonMap(http.Response response) {
    final decoded = _decodeJsonBody(response.body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException(
      statusCode: response.statusCode,
      code: 'INVALID_RESPONSE',
      message: 'Expected a JSON object from server',
    );
  }

  dynamic _decodeJsonBody(String body) {
    if (body.trim().isEmpty) {
      return null;
    }
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  ApiException _parseError(int statusCode, String body) {
    final decoded = _decodeJsonBody(body);
    if (decoded is Map<String, dynamic>) {
      final errorObj = decoded['error'];
      if (errorObj is Map<String, dynamic>) {
        final rawDetails = errorObj['details'];
        final code = (errorObj['code'] ?? 'HTTP_$statusCode').toString();
        return ApiException(
          statusCode: statusCode,
          code: code,
          message: serverMessage(
            code,
            (errorObj['message'] ??
                    tr(
                      'Request failed ($statusCode)',
                      'Permintaan gagal ($statusCode)',
                    ))
                .toString(),
          ),
          details: rawDetails is Map<String, dynamic>
              ? rawDetails
              : const <String, dynamic>{},
        );
      }
      final detail = decoded['detail'];
      if (detail is String && detail.isNotEmpty) {
        return ApiException(
          statusCode: statusCode,
          code: 'HTTP_$statusCode',
          message: detail,
        );
      }
    }
    final fallbackMessage = body.trim().isNotEmpty
        ? body.trim()
        : tr('Request failed with status $statusCode', 'Permintaan gagal ($statusCode)');
    return ApiException(
      statusCode: statusCode,
      code: 'HTTP_$statusCode',
      message: fallbackMessage,
    );
  }
}
