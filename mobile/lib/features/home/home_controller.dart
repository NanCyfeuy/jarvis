import 'package:flutter/foundation.dart';

import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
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
  List<FinanceCategoryItem> _financeCategories = const <FinanceCategoryItem>[];
  List<RoutineItem> _routines = const <RoutineItem>[];
  List<RoutinePresetItem> _routinePresets = const <RoutinePresetItem>[];
  RoutineRunItem? _lastRoutineRun;
  // Counts local changes to the routines, so that a reload which started before
  // one of them does not put the old list back.
  int _routinesRevision = 0;
  bool _isRefreshingBriefing = false;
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
  bool _disposed = false;

  DashboardSummary? get summary => _summary;
  DailyBriefingItem? get briefing => _briefing;
  CalendarEventsSnapshot? get calendarEvents => _calendarEvents;
  FinanceSummaryItem? get financeSummary => _financeSummary;
  List<FinanceCategoryItem> get financeCategories =>
      List<FinanceCategoryItem>.unmodifiable(_financeCategories);
  List<RoutineItem> get routines => List<RoutineItem>.unmodifiable(_routines);
  List<RoutinePresetItem> get routinePresets =>
      List<RoutinePresetItem>.unmodifiable(_routinePresets);
  RoutineRunItem? get lastRoutineRun => _lastRoutineRun;
  bool get isRefreshingBriefing => _isRefreshingBriefing;
  bool get isSubmittingRoutine => _isSubmittingRoutine;
  bool? get smartSlotConfigured => _smartSlotConfigured;
  List<ActionProposalItem> get pendingProposals =>
      List<ActionProposalItem>.unmodifiable(_pendingProposals);
  List<ActionProposalItem> get recentExecuted =>
      List<ActionProposalItem>.unmodifiable(_recentExecuted.map(_withNewTitle));

  // A stored action keeps the title it was executed with, so a later rename is
  // remembered here and applied over every reload.
  final Map<String, String> _newTitles = <String, String>{};

  /// Shows the title the created task or reminder was saved with.
  void renameCreatedItem(String proposalId, String title) {
    _newTitles[proposalId] = title;
    _safeNotify();
  }

  ActionProposalItem _withNewTitle(ActionProposalItem item) {
    final title = _newTitles[item.id];
    if (title == null) {
      return item;
    }
    return item.copyWith(
      result: CreatedItem.renameResult(item.actionType, item.result, title),
    );
  }
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get errorMessage => _errorMessage;
  Set<String> get busyProposalIds => Set<String>.unmodifiable(_busyProposalIds);
  Set<String> get busyTaskIds => Set<String>.unmodifiable(_busyTaskIds);
  Set<String> get busyRoutineIds => Set<String>.unmodifiable(_busyRoutineIds);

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

  Future<List<FinanceCategoryItem>> _fetchFinanceCategories() async {
    try {
      final decoded = await _apiClient.getJson('/api/v1/finance/categories');
      if (decoded is! Map<String, dynamic>) {
        return const <FinanceCategoryItem>[];
      }
      final rawItems = decoded['items'];
      if (rawItems is! List) {
        return const <FinanceCategoryItem>[];
      }
      return rawItems
          .whereType<Map>()
          .map(
            (item) => FinanceCategoryItem.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .toList();
    } catch (_) {
      return const <FinanceCategoryItem>[];
    }
  }

  Future<List<RoutineItem>> _requestRoutines() async {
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
  }

  Future<List<RoutineItem>> _fetchRoutines() async {
    try {
      return await _requestRoutines();
    } catch (_) {
      return const <RoutineItem>[];
    }
  }

  /// Reloads after a change; a failed request keeps the list already shown.
  Future<void> _refreshRoutines() async {
    try {
      _routines = await _requestRoutines();
      _routinesRevision++;
    } catch (e) {
      debugPrint('Could not reload routines: $e');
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
    final routinesRevision = _routinesRevision;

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
        _fetchFinanceCategories(),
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
      _financeCategories = results[7] as List<FinanceCategoryItem>;
      if (routinesRevision == _routinesRevision) {
        _routines = results[8] as List<RoutineItem>;
      }
      _routinePresets = results[9] as List<RoutinePresetItem>;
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
      _routinesRevision++;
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

  /// False when another routine is still being saved. A refused request throws,
  /// so that the form can show the reason.
  Future<bool> createCustomRoutine({
    required String name,
    required List<RoutineStepItem> steps,
    String triggerType = 'manual',
    String? scheduleTime,
    List<int>? scheduleDays,
  }) async {
    if (_isSubmittingRoutine) {
      return false;
    }
    _isSubmittingRoutine = true;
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
        'steps': steps.map((step) => step.toJson()).toList(),
      };
      final decoded = await _apiClient.postJson(
        '/api/v1/routines',
        body: body,
      );
      if (decoded is Map<String, dynamic>) {
        _routines = <RoutineItem>[..._routines, RoutineItem.fromJson(decoded)];
        _routinesRevision++;
      }
      await _refreshRoutines();
      return true;
    } finally {
      _isSubmittingRoutine = false;
      _safeNotify();
    }
  }

  /// Sends only [changes]. A refused request throws; a routine that no longer
  /// exists is also dropped from the list.
  Future<void> updateRoutine(
    String routineId,
    Map<String, dynamic> changes,
  ) async {
    try {
      final decoded = await _apiClient.patchJson(
        '/api/v1/routines/$routineId',
        body: changes,
      );
      if (decoded is Map<String, dynamic>) {
        final updated = RoutineItem.fromJson(decoded);
        _routines = _routines
            .map((item) => item.id == routineId ? updated : item)
            .toList();
        _routinesRevision++;
      } else {
        await _refreshRoutines();
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        _routines = _routines.where((item) => item.id != routineId).toList();
        if (_lastRoutineRun?.routineId == routineId) {
          _lastRoutineRun = null;
        }
        _routinesRevision++;
        await _refreshRoutines();
      }
      rethrow;
    } finally {
      _safeNotify();
    }
  }

  Future<RoutineRunPage> fetchRoutineRuns(String routineId) async {
    final decoded = await _apiClient.getJson(
      '/api/v1/routines/$routineId/runs',
      queryParameters: const <String, String>{'limit': '20'},
    );
    final rawItems = decoded is Map<String, dynamic> ? decoded['items'] : null;
    if (decoded is! Map<String, dynamic> || rawItems is! List) {
      throw const FormatException('Unexpected run history response.');
    }
    final items = rawItems
        .whereType<Map>()
        .map(
          (item) => RoutineRunItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
    final total = decoded['total'];
    return RoutineRunPage(
      items: items,
      total: total is int ? total : items.length,
    );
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
      _routinesRevision++;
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
      _routinesRevision++;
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
