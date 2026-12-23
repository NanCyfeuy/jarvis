import 'package:flutter/foundation.dart';

import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

class HomeController extends ChangeNotifier {
  HomeController({
    required JarvisApiClient apiClient,
    VoidCallback? onWorkspaceMutated,
  }) : _apiClient = apiClient,
       _onWorkspaceMutated = onWorkspaceMutated;

  final JarvisApiClient _apiClient;
  final VoidCallback? _onWorkspaceMutated;

  DashboardSummary? _summary;
  DailyBriefingItem? _briefing;
  CalendarEventsSnapshot? _calendarEvents;
  FinanceSummaryItem? _financeSummary;
  List<RoutineItem> _routines = const <RoutineItem>[];
  List<RoutinePresetItem> _routinePresets = const <RoutinePresetItem>[];
  RoutineRunItem? _lastRoutineRun;
  bool _isRefreshingBriefing = false;
  bool _isSubmittingFinance = false;
  bool _isSubmittingRoutine = false;
  bool? _smartSlotConfigured;
  List<ActionProposalItem> _pendingProposals = const <ActionProposalItem>[];
  List<ActionProposalItem> _recentExecuted = const <ActionProposalItem>[];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _errorMessage;
  final Set<String> _busyProposalIds = <String>{};
  final Set<String> _busyTaskIds = <String>{};
  final Set<String> _busyRoutineIds = <String>{};
  final Set<String> _busyTransactionIds = <String>{};
  bool _disposed = false;

  DashboardSummary? get summary => _summary;
  DailyBriefingItem? get briefing => _briefing;
  CalendarEventsSnapshot? get calendarEvents => _calendarEvents;
  FinanceSummaryItem? get financeSummary => _financeSummary;
  List<RoutineItem> get routines => List<RoutineItem>.unmodifiable(_routines);
  List<RoutinePresetItem> get routinePresets =>
      List<RoutinePresetItem>.unmodifiable(_routinePresets);
  RoutineRunItem? get lastRoutineRun => _lastRoutineRun;
  bool get isRefreshingBriefing => _isRefreshingBriefing;
  bool get isSubmittingFinance => _isSubmittingFinance;
  bool get isSubmittingRoutine => _isSubmittingRoutine;
  bool? get smartSlotConfigured => _smartSlotConfigured;
  List<ActionProposalItem> get pendingProposals =>
      List<ActionProposalItem>.unmodifiable(_pendingProposals);
  List<ActionProposalItem> get recentExecuted =>
      List<ActionProposalItem>.unmodifiable(_recentExecuted);
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get errorMessage => _errorMessage;
  Set<String> get busyProposalIds => Set<String>.unmodifiable(_busyProposalIds);
  Set<String> get busyTaskIds => Set<String>.unmodifiable(_busyTaskIds);
  Set<String> get busyRoutineIds => Set<String>.unmodifiable(_busyRoutineIds);
  Set<String> get busyTransactionIds =>
      Set<String>.unmodifiable(_busyTransactionIds);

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

  List<ActionProposalItem> _parseProposalList(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return const <ActionProposalItem>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <ActionProposalItem>[];
    }
    return rawItems
        .whereType<Map>()
        .map(
          (item) => ActionProposalItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  Future<bool?> _fetchSmartSlotConfigured() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/llm-configs');
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final rawItems = decoded['items'];
      if (rawItems is! List) {
        return null;
      }
      for (final item in rawItems.whereType<Map>()) {
        final config = LlmSlotConfig.fromJson(
          item.map((k, v) => MapEntry(k.toString(), v)),
        );
        if (config.slot == 'smart') {
          return config.isActive && config.source != 'unconfigured';
        }
      }
      return false;
    } catch (_) {
      return null;
    }
  }

  Future<DailyBriefingItem?> _fetchTodayBriefing() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/briefings/today');
      if (decoded is Map<String, dynamic> &&
          decoded['summary_text'] is String &&
          (decoded['summary_text'] as String).trim().isNotEmpty) {
        return DailyBriefingItem.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<CalendarEventsSnapshot?> _fetchTodayCalendarEvents() async {
    try {
      final nowLocal = DateTime.now();
      final startOfTodayUtc = DateTime(
        nowLocal.year,
        nowLocal.month,
        nowLocal.day,
      ).toUtc();
      final endOfTodayUtc = DateTime(
        nowLocal.year,
        nowLocal.month,
        nowLocal.day,
        23,
        59,
        59,
      ).toUtc();
      final decoded = await _apiClient.getJson(
        '/api/v1/calendar/events',
        queryParameters: <String, String>{
          'time_min': startOfTodayUtc.toIso8601String(),
          'time_max': endOfTodayUtc.toIso8601String(),
        },
      );
      if (decoded is Map<String, dynamic> && decoded.containsKey('connected')) {
        return CalendarEventsSnapshot.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<FinanceSummaryItem?> _fetchFinanceSummary() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/finance/summary');
      if (decoded is Map<String, dynamic> &&
          decoded.containsKey('total_expense')) {
        return FinanceSummaryItem.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<RoutineItem>> _fetchRoutines() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/routines');
      if (decoded is! Map<String, dynamic>) {
        return const <RoutineItem>[];
      }
      final rawItems = decoded['items'];
      if (rawItems is! List) {
        return const <RoutineItem>[];
      }
      return rawItems
          .whereType<Map>()
          .map(
            (item) => RoutineItem.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .toList();
    } catch (_) {
      return const <RoutineItem>[];
    }
  }

  Future<List<RoutinePresetItem>> _fetchRoutinePresets() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/routines/presets');
      if (decoded is! Map<String, dynamic>) {
        return const <RoutinePresetItem>[];
      }
      final rawItems = decoded['items'];
      if (rawItems is! List) {
        return const <RoutinePresetItem>[];
      }
      return rawItems
          .whereType<Map>()
          .map(
            (item) => RoutinePresetItem.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .toList();
    } catch (_) {
      return const <RoutinePresetItem>[];
    }
  }

  Future<void> load() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        _apiClient.getJson('/api/v1/dashboard/summary'),
        _apiClient.getJson(
          '/api/v1/actions',
          queryParameters: const <String, String>{
            'status': 'pending',
            'limit': '20',
          },
        ),
        _apiClient.getJson(
          '/api/v1/actions',
          queryParameters: const <String, String>{
            'status': 'executed',
            'limit': '5',
          },
        ),
        _fetchSmartSlotConfigured(),
        _fetchTodayBriefing(),
        _fetchTodayCalendarEvents(),
        _fetchFinanceSummary(),
        _fetchRoutines(),
        _fetchRoutinePresets(),
      ]);

      final summaryJson = results[0];
      if (summaryJson is Map<String, dynamic>) {
        _summary = DashboardSummary.fromJson(summaryJson);
      }
      _pendingProposals = _parseProposalList(results[1]);
      _recentExecuted = _parseProposalList(results[2]);
      _smartSlotConfigured = results[3] as bool?;
      _briefing = results[4] as DailyBriefingItem?;
      _calendarEvents = results[5] as CalendarEventsSnapshot?;
      _financeSummary = results[6] as FinanceSummaryItem?;
      _routines = results[7] as List<RoutineItem>;
      _routinePresets = results[8] as List<RoutinePresetItem>;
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

  Future<void> refreshBriefing() async {
    if (_isRefreshingBriefing) {
      return;
    }
    _isRefreshingBriefing = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/briefings/today/refresh',
      );
      if (decoded is Map<String, dynamic>) {
        _briefing = DailyBriefingItem.fromJson(decoded);
      }
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isRefreshingBriefing = false;
      _safeNotify();
    }
  }

  Future<void> approveProposal(
    String id, {
    Map<String, dynamic>? payloadOverride,
  }) async {
    if (_busyProposalIds.contains(id)) {
      return;
    }
    _busyProposalIds.add(id);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.postJson(
        '/api/v1/actions/$id/approve',
        body: payloadOverride != null
            ? <String, dynamic>{'payload_override': payloadOverride}
            : null,
      );
      _pendingProposals = _pendingProposals
          .where((item) => item.id != id)
          .toList();
      _safeNotify();
      await load();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyProposalIds.remove(id);
      _safeNotify();
    }
  }

  Future<void> rejectProposal(String id, {String? reason}) async {
    if (_busyProposalIds.contains(id)) {
      return;
    }
    _busyProposalIds.add(id);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.postJson(
        '/api/v1/actions/$id/reject',
        body: reason != null && reason.trim().isNotEmpty
            ? <String, dynamic>{'reason': reason.trim()}
            : null,
      );
      _pendingProposals = _pendingProposals
          .where((item) => item.id != id)
          .toList();
      _safeNotify();
      await load();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyProposalIds.remove(id);
      _safeNotify();
    }
  }

  Future<void> undoProposal(String id) async {
    if (_busyProposalIds.contains(id)) {
      return;
    }
    _busyProposalIds.add(id);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.postJson('/api/v1/actions/$id/undo');
      _recentExecuted = _recentExecuted
          .map(
            (item) => item.id == id
                ? item.copyWith(status: 'undone', canUndo: false)
                : item,
          )
          .toList();
      _safeNotify();
      await load();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyProposalIds.remove(id);
      _safeNotify();
    }
  }

  Future<void> toggleTaskDone(TaskItem task) async {
    if (_busyTaskIds.contains(task.id)) {
      return;
    }
    _busyTaskIds.add(task.id);
    _errorMessage = null;
    _safeNotify();

    try {
      final nextStatus = task.isDone ? 'todo' : 'done';
      final decoded = await _apiClient.patchJson(
        '/api/v1/tasks/${task.id}',
        body: <String, dynamic>{'status': nextStatus},
      );
      final updated = decoded is Map<String, dynamic>
          ? TaskItem.fromJson(decoded)
          : task.copyWith(status: nextStatus);
      final currentSummary = _summary;
      if (currentSummary != null) {
        final updatedTasks = currentSummary.todayTasks
            .map((item) => item.id == task.id ? updated : item)
            .toList();
        _summary = currentSummary.copyWith(todayTasks: updatedTasks);
      }
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyTaskIds.remove(task.id);
      _safeNotify();
    }
  }

  Future<bool> recordQuickTransaction({
    required String txType,
    required double amount,
    required String description,
    String? category,
    String currency = 'IDR',
  }) async {
    if (_isSubmittingFinance) {
      return false;
    }
    _isSubmittingFinance = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final trimmedCategory = category?.trim();
      final body = <String, dynamic>{
        'tx_type': txType,
        'amount': amount,
        'description': description.trim(),
        'currency': currency,
        if (trimmedCategory != null && trimmedCategory.isNotEmpty)
          'category': trimmedCategory,
      };
      await _apiClient.postJson('/api/v1/finance/transactions', body: body);
      final refreshed = await Future.wait<dynamic>([
        _fetchFinanceSummary(),
        _fetchTodayBriefing(),
      ]);
      final nextFinance = refreshed[0] as FinanceSummaryItem?;
      if (nextFinance != null) {
        _financeSummary = nextFinance;
      }
      final nextBriefing = refreshed[1] as DailyBriefingItem?;
      if (nextBriefing != null) {
        _briefing = nextBriefing;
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
      _isSubmittingFinance = false;
      _safeNotify();
    }
  }

  Future<List<FinanceTransactionItem>> fetchTransactions({
    required String month,
    String? txType,
    int limit = 100,
  }) async {
    final trimmedType = txType?.trim();
    final queryParameters = <String, String>{
      'month': month,
      'limit': limit.toString(),
      if (trimmedType != null && trimmedType.isNotEmpty) 'tx_type': trimmedType,
    };
    final decoded = await _apiClient.getJson(
      '/api/v1/finance/transactions',
      queryParameters: queryParameters,
    );
    if (decoded is! Map<String, dynamic>) {
      return const <FinanceTransactionItem>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <FinanceTransactionItem>[];
    }
    return rawItems
        .whereType<Map>()
        .map(
          (item) => FinanceTransactionItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  Future<bool> deleteTransaction(String transactionId) async {
    if (_busyTransactionIds.contains(transactionId)) {
      return false;
    }
    _busyTransactionIds.add(transactionId);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/finance/transactions/$transactionId');
      final refreshed = await Future.wait<dynamic>([
        _fetchFinanceSummary(),
        _fetchTodayBriefing(),
      ]);
      final nextFinance = refreshed[0] as FinanceSummaryItem?;
      if (nextFinance != null) {
        _financeSummary = nextFinance;
      }
      final nextBriefing = refreshed[1] as DailyBriefingItem?;
      if (nextBriefing != null) {
        _briefing = nextBriefing;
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
      _busyTransactionIds.remove(transactionId);
      _safeNotify();
    }
  }

  Future<FinanceTransactionItem?> updateTransaction(
    String transactionId, {
    double? amount,
    String? category,
  }) async {
    if (_busyTransactionIds.contains(transactionId)) {
      return null;
    }
    final body = <String, dynamic>{};
    if (amount != null) {
      if (!amount.isFinite || amount <= 0) {
        return null;
      }
      body['amount'] = amount;
    }
    if (category != null) {
      final trimmed = category.trim().toLowerCase();
      if (trimmed.isEmpty) {
        return null;
      }
      body['category'] = trimmed;
    }
    if (body.isEmpty) {
      return null;
    }

    _busyTransactionIds.add(transactionId);
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.patchJson(
        '/api/v1/finance/transactions/$transactionId',
        body: body,
      );
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final updated = FinanceTransactionItem.fromJson(decoded);
      final refreshed = await Future.wait<dynamic>([
        _fetchFinanceSummary(),
        _fetchTodayBriefing(),
      ]);
      final nextFinance = refreshed[0] as FinanceSummaryItem?;
      if (nextFinance != null) {
        _financeSummary = nextFinance;
      }
      final nextBriefing = refreshed[1] as DailyBriefingItem?;
      if (nextBriefing != null) {
        _briefing = nextBriefing;
      }
      _onWorkspaceMutated?.call();
      return updated;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _busyTransactionIds.remove(transactionId);
      _safeNotify();
    }
  }

  Future<bool> upsertBudget({
    required String category,
    required double monthlyLimit,
    String currency = 'IDR',
  }) async {
    if (_isSubmittingFinance) {
      return false;
    }
    _isSubmittingFinance = true;
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.putJson(
        '/api/v1/finance/budgets',
        body: <String, dynamic>{
          'category': category.trim(),
          'monthly_limit': monthlyLimit,
          'currency': currency,
        },
      );
      final refreshed = await Future.wait<dynamic>([
        _fetchFinanceSummary(),
        _fetchTodayBriefing(),
      ]);
      final nextFinance = refreshed[0] as FinanceSummaryItem?;
      if (nextFinance != null) {
        _financeSummary = nextFinance;
      }
      final nextBriefing = refreshed[1] as DailyBriefingItem?;
      if (nextBriefing != null) {
        _briefing = nextBriefing;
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
      _isSubmittingFinance = false;
      _safeNotify();
    }
  }

  Future<bool> installRoutinePreset(String slug) async {
    if (_isSubmittingRoutine) {
      return false;
    }
    _isSubmittingRoutine = true;
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.postJson('/api/v1/routines/presets/$slug/install');
      _routines = await _fetchRoutines();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isSubmittingRoutine = false;
      _safeNotify();
    }
  }

  Future<bool> createCustomRoutine({
    required String name,
    required List<String> stepTypes,
    String triggerType = 'manual',
    String? scheduleTime,
    List<int>? scheduleDays,
  }) async {
    if (_isSubmittingRoutine) {
      return false;
    }
    _isSubmittingRoutine = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final trimmedScheduleTime = scheduleTime?.trim();
      final body = <String, dynamic>{
        'name': name.trim(),
        'trigger_type': triggerType,
        if (trimmedScheduleTime != null && trimmedScheduleTime.isNotEmpty)
          'schedule_time': trimmedScheduleTime,
        if (scheduleDays != null && scheduleDays.isNotEmpty)
          'schedule_days': scheduleDays,
        'steps': stepTypes
            .map(
              (t) => <String, dynamic>{
                'step_type': t,
                'config': <String, dynamic>{},
              },
            )
            .toList(),
      };
      await _apiClient.postJson('/api/v1/routines', body: body);
      _routines = await _fetchRoutines();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isSubmittingRoutine = false;
      _safeNotify();
    }
  }

  Future<bool> toggleRoutineEnabled(RoutineItem routine) async {
    if (_busyRoutineIds.contains(routine.id)) {
      return false;
    }
    _busyRoutineIds.add(routine.id);
    _errorMessage = null;
    _safeNotify();

    try {
      final nextEnabled = !routine.isEnabled;
      final decoded = await _apiClient.patchJson(
        '/api/v1/routines/${routine.id}',
        body: <String, dynamic>{'is_enabled': nextEnabled},
      );
      final updated = decoded is Map<String, dynamic>
          ? RoutineItem.fromJson(decoded)
          : routine.copyWith(isEnabled: nextEnabled);
      _routines = _routines
          .map((item) => item.id == routine.id ? updated : item)
          .toList();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyRoutineIds.remove(routine.id);
      _safeNotify();
    }
  }

  Future<bool> deleteRoutine(String routineId) async {
    if (_busyRoutineIds.contains(routineId)) {
      return false;
    }
    _busyRoutineIds.add(routineId);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/routines/$routineId');
      _routines = _routines.where((item) => item.id != routineId).toList();
      if (_lastRoutineRun?.routineId == routineId) {
        _lastRoutineRun = null;
      }
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyRoutineIds.remove(routineId);
      _safeNotify();
    }
  }

  Future<RoutineRunItem?> runRoutine(
    String routineId, {
    bool dryRun = false,
  }) async {
    if (_busyRoutineIds.contains(routineId)) {
      return null;
    }
    _busyRoutineIds.add(routineId);
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/routines/$routineId/run',
        body: <String, dynamic>{'dry_run': dryRun},
        timeout: _apiClient.startupTimeout,
      );
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final run = RoutineRunItem.fromJson(decoded);
      _lastRoutineRun = run;
      _safeNotify();
      if (!dryRun) {
        await load();
        _onWorkspaceMutated?.call();
      }
      return run;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _busyRoutineIds.remove(routineId);
      _safeNotify();
    }
  }
}
