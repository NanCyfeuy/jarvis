import 'package:flutter/foundation.dart';

import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

class ProfileController extends ChangeNotifier {
  ProfileController({
    required JarvisApiClient apiClient,
    VoidCallback? onWorkspaceMutated,
  }) : _apiClient = apiClient,
       _onWorkspaceMutated = onWorkspaceMutated;

  final JarvisApiClient _apiClient;
  final VoidCallback? _onWorkspaceMutated;

  List<MemoryItem> _memories = const <MemoryItem>[];
  String? _memoryCategoryFilter;
  String _memorySearchQuery = '';
  List<LlmSlotConfig> _llmSlots = const <LlmSlotConfig>[];
  LlmSlotTestResult? _lastTestResult;
  UserPreferences? _preferences;
  List<AuditLogEntry> _auditLogs = const <AuditLogEntry>[];
  int _auditLogsTotal = 0;
  int _auditGeneration = 0;
  bool _auditEndReached = false;
  bool _isLoadingMoreAuditLogs = false;
  String? _auditError;
  List<IntegrationCatalogItem> _integrations = const <IntegrationCatalogItem>[];

  bool _isLoading = false;
  bool _hasLoaded = false;
  bool _isSubmitting = false;
  bool _isSavingPreferences = false;
  bool _isRefreshingIntegrations = false;
  String? _testingSlot;
  String? _errorMessage;
  final Set<String> _busyMemoryIds = <String>{};
  final Set<String> _busyAutonomyKeys = <String>{};
  final Set<String> _busyIntegrationProviders = <String>{};
  bool _disposed = false;

  static const List<String> defaultAutonomyKeys = <String>[
    'create_task',
    'update_task',
    'create_reminder',
    'delete_task',
    'propose_task_breakdown',
    'save_memory_implicit',
    'delete_memory',
  ];

  static int defaultLevelForAutonomyKey(String actionKey) {
    switch (actionKey) {
      case 'create_task':
      case 'update_task':
      case 'create_reminder':
      case 'save_memory_explicit':
        return 4;
      default:
        return 3;
    }
  }

  List<MemoryItem> get memories => List<MemoryItem>.unmodifiable(_memories);
  String? get memoryCategoryFilter => _memoryCategoryFilter;
  String get memorySearchQuery => _memorySearchQuery;

  List<MemoryItem> get filteredMemories {
    final category = _memoryCategoryFilter;
    final query = _memorySearchQuery.trim().toLowerCase();
    return List<MemoryItem>.unmodifiable(
      _memories.where((item) {
        if (category != null && category.isNotEmpty && item.category != category) {
          return false;
        }
        if (query.isEmpty) {
          return true;
        }
        if (item.content.toLowerCase().contains(query)) {
          return true;
        }
        if (item.category.toLowerCase().contains(query)) {
          return true;
        }
        return item.tags.any((tag) => tag.toLowerCase().contains(query));
      }),
    );
  }

  int get activeMemoriesCount => _memories.where((item) => item.isActive).length;
  List<LlmSlotConfig> get llmSlots => List<LlmSlotConfig>.unmodifiable(_llmSlots);
  LlmSlotTestResult? get lastTestResult => _lastTestResult;
  UserPreferences? get preferences => _preferences;
  List<AuditLogEntry> get auditLogs => List<AuditLogEntry>.unmodifiable(_auditLogs);
  int get auditLogsTotal => _auditLogsTotal;
  bool get hasMoreAuditLogs =>
      !_auditEndReached && _auditLogs.length < _auditLogsTotal;
  bool get isLoadingMoreAuditLogs => _isLoadingMoreAuditLogs;
  String? get auditError => _auditError;
  List<IntegrationCatalogItem> get integrations =>
      List<IntegrationCatalogItem>.unmodifiable(_integrations);
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  bool get isSubmitting => _isSubmitting;
  bool get isSavingPreferences => _isSavingPreferences;
  bool get isRefreshingIntegrations => _isRefreshingIntegrations;
  String? get testingSlot => _testingSlot;
  String? get errorMessage => _errorMessage;
  Set<String> get busyMemoryIds => Set<String>.unmodifiable(_busyMemoryIds);
  Set<String> get busyAutonomyKeys => Set<String>.unmodifiable(_busyAutonomyKeys);
  Set<String> get busyIntegrationProviders =>
      Set<String>.unmodifiable(_busyIntegrationProviders);

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Map<String, dynamic> _asMap(Map<dynamic, dynamic> raw) {
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }

  List<MemoryItem> _parseMemories(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return const <MemoryItem>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <MemoryItem>[];
    }
    return rawItems
        .whereType<Map>()
        .map((item) => MemoryItem.fromJson(_asMap(item)))
        .toList();
  }

  List<LlmSlotConfig> _parseLlmSlots(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return const <LlmSlotConfig>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <LlmSlotConfig>[];
    }
    return rawItems
        .whereType<Map>()
        .map((item) => LlmSlotConfig.fromJson(_asMap(item)))
        .toList();
  }

  List<AuditLogEntry> _parseAuditLogs(List<dynamic> rawItems) {
    return rawItems
        .whereType<Map>()
        .map((item) => AuditLogEntry.fromJson(_asMap(item)))
        .toList();
  }

  /// Replaces the list with a first page; later pages still in flight are stale.
  void _applyAuditLogsResponse(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return;
    }
    _auditGeneration++;
    _auditEndReached = false;
    _isLoadingMoreAuditLogs = false;
    _auditError = null;
    final rawItems = decoded['items'];
    if (rawItems is List) {
      _auditLogs = _parseAuditLogs(rawItems);
    }
    final rawTotal = decoded['total'];
    if (rawTotal is int) {
      _auditLogsTotal = rawTotal;
    } else if (rawTotal is num) {
      _auditLogsTotal = rawTotal.toInt();
    } else {
      _auditLogsTotal = _auditLogs.length;
    }
  }

  List<IntegrationCatalogItem> _parseIntegrations(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return const <IntegrationCatalogItem>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <IntegrationCatalogItem>[];
    }
    return rawItems
        .whereType<Map>()
        .map((item) => IntegrationCatalogItem.fromJson(_asMap(item)))
        .toList();
  }

  Future<List<IntegrationCatalogItem>?> _fetchIntegrationsBestEffort() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/integrations');
      if (decoded is Map<String, dynamic> && decoded['items'] is List) {
        return _parseIntegrations(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  bool _integrationsChanged(
    List<IntegrationCatalogItem> previous,
    List<IntegrationCatalogItem> next,
  ) {
    if (previous.length != next.length) {
      return true;
    }
    final prevByProvider = <String, IntegrationCatalogItem>{
      for (final item in previous) item.provider: item,
    };
    for (final item in next) {
      final prev = prevByProvider[item.provider];
      if (prev == null) {
        return true;
      }
      final prevConn = prev.connection;
      final nextConn = item.connection;
      if (prevConn?.id != nextConn?.id ||
          prevConn?.status != nextConn?.status ||
          prevConn?.authType != nextConn?.authType ||
          prevConn?.accountLabel != nextConn?.accountLabel) {
        return true;
      }
    }
    return false;
  }

  Future<void> refreshIntegrations({
    bool notifyWorkspaceOnChange = false,
  }) async {
    if (_isRefreshingIntegrations) {
      return;
    }
    _isRefreshingIntegrations = true;
    _safeNotify();

    try {
      final refreshed = await _fetchIntegrationsBestEffort();
      if (refreshed != null) {
        final changed = _integrationsChanged(_integrations, refreshed);
        _integrations = refreshed;
        if (notifyWorkspaceOnChange && changed) {
          _onWorkspaceMutated?.call();
        }
      }
    } finally {
      _isRefreshingIntegrations = false;
      _safeNotify();
    }
  }

  Future<void> load() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        _apiClient.getJson('/api/v1/memories'),
        _apiClient.getJson('/api/v1/llm-configs'),
        _apiClient.getJson('/api/v1/preferences'),
        _apiClient.getJson(
          '/api/v1/audit-logs',
          queryParameters: const <String, String>{'limit': '50', 'offset': '0'},
        ),
        _fetchIntegrationsBestEffort(),
      ]);

      _memories = _parseMemories(results[0]);
      _llmSlots = _parseLlmSlots(results[1]);
      if (results[2] is Map<String, dynamic>) {
        _preferences = UserPreferences.fromJson(
          results[2] as Map<String, dynamic>,
        );
      }
      _applyAuditLogsResponse(results[3]);
      final fetchedIntegrations = results[4] as List<IntegrationCatalogItem>?;
      if (fetchedIntegrations != null) {
        _integrations = fetchedIntegrations;
      }
      _errorMessage = null;
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isLoading = false;
      _hasLoaded = true;
      _safeNotify();
    }
  }

  void setMemoryCategoryFilter(String? category) {
    final normalized = (category == null || category.trim().isEmpty)
        ? null
        : category.trim();
    if (_memoryCategoryFilter == normalized) {
      return;
    }
    _memoryCategoryFilter = normalized;
    _safeNotify();
  }

  void setMemorySearchQuery(String query) {
    if (_memorySearchQuery == query) {
      return;
    }
    _memorySearchQuery = query;
    _safeNotify();
  }

  Future<bool> createMemory({
    required String category,
    required String content,
    List<String> tags = const <String>[],
  }) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      _errorMessage = 'Memory content cannot be empty.';
      _safeNotify();
      return false;
    }

    _isSubmitting = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final cleanedTags = tags
          .map((tag) => tag.trim())
          .where((tag) => tag.isNotEmpty)
          .toList();
      final decoded = await _apiClient.postJson(
        '/api/v1/memories',
        body: <String, dynamic>{
          'category': category,
          'content': trimmed,
          'tags': cleanedTags,
        },
      );
      if (decoded is Map<String, dynamic>) {
        _memories = <MemoryItem>[MemoryItem.fromJson(decoded), ..._memories];
      }
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<bool> updateMemory(
    String id, {
    String? category,
    String? content,
    List<String>? tags,
    bool? isActive,
  }) async {
    if (_busyMemoryIds.contains(id)) {
      return false;
    }
    _busyMemoryIds.add(id);
    _errorMessage = null;
    _safeNotify();

    try {
      final body = <String, dynamic>{};
      if (category != null) {
        body['category'] = category;
      }
      if (content != null) {
        final trimmed = content.trim();
        if (trimmed.isEmpty) {
          _errorMessage = 'Memory content cannot be empty.';
          return false;
        }
        body['content'] = trimmed;
      }
      if (tags != null) {
        body['tags'] = tags
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .toList();
      }
      if (isActive != null) {
        body['is_active'] = isActive;
      }

      final decoded = await _apiClient.patchJson(
        '/api/v1/memories/$id',
        body: body,
      );
      if (decoded is Map<String, dynamic>) {
        final updated = MemoryItem.fromJson(decoded);
        _memories = _memories
            .map((item) => item.id == id ? updated : item)
            .toList();
      } else {
        _memories = _memories
            .map(
              (item) => item.id == id
                  ? item.copyWith(
                      category: category,
                      content: content?.trim(),
                      tags: tags,
                      isActive: isActive,
                    )
                  : item,
            )
            .toList();
      }
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyMemoryIds.remove(id);
      _safeNotify();
    }
  }

  Future<void> toggleMemoryActive(MemoryItem item) async {
    await updateMemory(item.id, isActive: !item.isActive);
  }

  Future<bool> deleteMemory(String id) async {
    if (_busyMemoryIds.contains(id)) {
      return false;
    }
    _busyMemoryIds.add(id);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/memories/$id');
      _memories = _memories.where((item) => item.id != id).toList();
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyMemoryIds.remove(id);
      _safeNotify();
    }
  }

  Future<bool> saveLlmSlot({
    required String slot,
    required String provider,
    required String modelName,
    String? baseUrl,
    String? apiKey,
  }) async {
    final trimmedModel = modelName.trim();
    if (trimmedModel.isEmpty) {
      _errorMessage = 'Model name is required.';
      _safeNotify();
      return false;
    }

    _isSubmitting = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final trimmedBaseUrl = baseUrl?.trim();
      final trimmedKey = apiKey?.trim();
      final body = <String, dynamic>{
        'provider': provider,
        'model_name': trimmedModel,
        'base_url': (trimmedBaseUrl != null && trimmedBaseUrl.isNotEmpty)
            ? trimmedBaseUrl
            : null,
        if (trimmedKey != null && trimmedKey.isNotEmpty) 'api_key': trimmedKey,
        'is_active': true,
      };
      final decoded = await _apiClient.putJson(
        '/api/v1/llm-configs/$slot',
        body: body,
      );
      if (decoded is Map<String, dynamic>) {
        final updated = LlmSlotConfig.fromJson(decoded);
        final existingIdx = _llmSlots.indexWhere((item) => item.slot == slot);
        if (existingIdx >= 0) {
          final next = List<LlmSlotConfig>.from(_llmSlots);
          next[existingIdx] = updated;
          _llmSlots = next;
        } else {
          _llmSlots = <LlmSlotConfig>[..._llmSlots, updated];
        }
      }
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<bool> resetLlmSlot(String slot) async {
    _isSubmitting = true;
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/llm-configs/$slot');
      final refreshed = await _apiClient.getJson('/api/v1/llm-configs');
      _llmSlots = _parseLlmSlots(refreshed);
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<LlmSlotTestResult?> testLlmSlot(String slot) async {
    if (_testingSlot != null) {
      return null;
    }
    _testingSlot = slot;
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/llm-configs/$slot/test',
      );
      if (decoded is Map<String, dynamic>) {
        _lastTestResult = LlmSlotTestResult.fromJson(decoded);
      }
      return _lastTestResult;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _testingSlot = null;
      _safeNotify();
    }
  }

  Future<bool> updatePersonalization({
    required String timezone,
    required String language,
    required String proactivityLevel,
    required bool quietHoursEnabled,
    String quietStart = '22:00',
    String quietEnd = '07:00',
  }) async {
    if (_isSavingPreferences) {
      return false;
    }
    final trimmedTimezone = timezone.trim();
    if (trimmedTimezone.isEmpty) {
      _errorMessage = 'Timezone is required.';
      _safeNotify();
      return false;
    }

    _isSavingPreferences = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final start = quietStart.trim().isEmpty ? '22:00' : quietStart.trim();
      final end = quietEnd.trim().isEmpty ? '07:00' : quietEnd.trim();
      final quietHoursPayload = <String, dynamic>{
        'enabled': quietHoursEnabled,
        'start': start,
        'end': end,
      };
      final decoded = await _apiClient.patchJson(
        '/api/v1/preferences',
        body: <String, dynamic>{
          'timezone': trimmedTimezone,
          'language': language,
          'proactivity_level': proactivityLevel,
          'quiet_hours': quietHoursPayload,
        },
      );
      if (decoded is Map<String, dynamic>) {
        _preferences = UserPreferences.fromJson(decoded);
      } else if (_preferences != null) {
        _preferences = _preferences!.copyWith(
          timezone: trimmedTimezone,
          language: language,
          proactivityLevel: proactivityLevel,
          quietHours: quietHoursPayload,
        );
      }
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isSavingPreferences = false;
      _safeNotify();
    }
  }

  Future<void> toggleAutonomyRule(String actionKey) async {
    if (_busyAutonomyKeys.contains(actionKey)) {
      return;
    }
    _busyAutonomyKeys.add(actionKey);
    _errorMessage = null;
    _safeNotify();

    try {
      final currentLevel =
          _preferences?.autonomyRules[actionKey] ??
          defaultLevelForAutonomyKey(actionKey);
      final nextLevel = currentLevel == 4 ? 3 : 4;

      final decoded = await _apiClient.patchJson(
        '/api/v1/preferences',
        body: <String, dynamic>{
          'autonomy_rules': <String, int>{actionKey: nextLevel},
        },
      );
      if (decoded is Map<String, dynamic>) {
        _preferences = UserPreferences.fromJson(decoded);
      } else if (_preferences != null) {
        final nextRules = Map<String, int>.from(_preferences!.autonomyRules);
        nextRules[actionKey] = nextLevel;
        _preferences = _preferences!.copyWith(autonomyRules: nextRules);
      }
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyAutonomyKeys.remove(actionKey);
      _safeNotify();
    }
  }

  static const int _auditPageSize = 50;

  Future<dynamic> _fetchAuditPage(int offset) {
    return _apiClient.getJson(
      '/api/v1/audit-logs',
      queryParameters: <String, String>{
        'limit': '$_auditPageSize',
        'offset': '$offset',
      },
    );
  }

  Future<void> loadAuditLogs() async {
    _auditError = null;
    _safeNotify();

    try {
      _applyAuditLogsResponse(await _fetchAuditPage(0));
    } on ApiException catch (e) {
      _auditError = e.message;
    } catch (e) {
      _auditError = e.toString();
    } finally {
      _safeNotify();
    }
  }

  Future<void> loadMoreAuditLogs() async {
    if (_isLoadingMoreAuditLogs || !hasMoreAuditLogs) {
      return;
    }
    final generation = _auditGeneration;
    _isLoadingMoreAuditLogs = true;
    _auditError = null;
    _safeNotify();

    try {
      final decoded = await _fetchAuditPage(_auditLogs.length);
      if (generation != _auditGeneration) {
        return;
      }
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        _auditError = 'Unexpected audit log response.';
        return;
      }
      final page = _parseAuditLogs(decoded['items'] as List);
      final known = _auditLogs.map((entry) => entry.id).toSet();
      final added = page.where((entry) => known.add(entry.id)).toList();
      _auditLogs = <AuditLogEntry>[..._auditLogs, ...added];
      final total = decoded['total'];
      if (total is num) {
        _auditLogsTotal = total.toInt();
      }
      // A page with nothing new would be requested again at the same offset.
      _auditEndReached = page.length < _auditPageSize || added.isEmpty;
    } on ApiException catch (e) {
      if (generation == _auditGeneration) {
        _auditError = e.message;
      }
    } catch (e) {
      if (generation == _auditGeneration) {
        _auditError = e.toString();
      }
    } finally {
      if (generation == _auditGeneration) {
        _isLoadingMoreAuditLogs = false;
      }
      _safeNotify();
    }
  }

  Future<OAuthAuthorizeInfo?> startOAuthAuthorize(String provider) async {
    if (_busyIntegrationProviders.contains(provider)) {
      return null;
    }
    _busyIntegrationProviders.add(provider);
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/integrations/$provider/authorize',
      );
      if (decoded is Map<String, dynamic>) {
        return OAuthAuthorizeInfo.fromJson(decoded);
      }
      _errorMessage = 'Invalid authorization response.';
      return null;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _busyIntegrationProviders.remove(provider);
      _safeNotify();
    }
  }

  /// Saves the user's own Google client. Returns the problem, or null.
  Future<String?> saveGoogleClient({
    required String clientId,
    required String clientSecret,
  }) async {
    try {
      await _apiClient.putJson(
        '/api/v1/integrations/google/client',
        body: <String, dynamic>{
          'client_id': clientId.trim(),
          'client_secret': clientSecret.trim(),
        },
      );
    } on ApiException catch (e) {
      return e.message;
    }
    _integrations = await _fetchIntegrationsBestEffort() ?? _integrations;
    _safeNotify();
    return null;
  }

  Future<bool> connectDirectIntegration({
    required String provider,
    required String authType,
    required String credential,
    String? accountLabel,
  }) async {
    if (_busyIntegrationProviders.contains(provider)) {
      return false;
    }
    final trimmedCredential = credential.trim();
    if (trimmedCredential.isEmpty) {
      _errorMessage = 'Credential is required.';
      _safeNotify();
      return false;
    }

    _busyIntegrationProviders.add(provider);
    _errorMessage = null;
    _safeNotify();

    try {
      final trimmedLabel = accountLabel?.trim();
      final decoded = await _apiClient.postJson(
        '/api/v1/integrations/$provider/connect',
        body: <String, dynamic>{
          'auth_type': authType,
          'credential': trimmedCredential,
          if (trimmedLabel != null && trimmedLabel.isNotEmpty)
            'account_label': trimmedLabel,
        },
      );

      final refreshed = await _fetchIntegrationsBestEffort();
      if (refreshed != null) {
        _integrations = refreshed;
      } else if (decoded is Map<String, dynamic>) {
        final conn = IntegrationConnectionItem.fromJson(decoded);
        _integrations = _integrations
            .map(
              (item) =>
                  item.provider == provider ? item.copyWith(connection: conn) : item,
            )
            .toList();
      }
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyIntegrationProviders.remove(provider);
      _safeNotify();
    }
  }

  Future<bool> disconnectIntegration(String provider) async {
    if (_busyIntegrationProviders.contains(provider)) {
      return false;
    }
    _busyIntegrationProviders.add(provider);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/integrations/$provider');
      final refreshed = await _fetchIntegrationsBestEffort();
      if (refreshed != null) {
        _integrations = refreshed;
      } else {
        _integrations = _integrations
            .map(
              (item) => item.provider == provider
                  ? item.copyWith(clearConnection: true)
                  : item,
            )
            .toList();
      }
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyIntegrationProviders.remove(provider);
      _safeNotify();
    }
  }
}
