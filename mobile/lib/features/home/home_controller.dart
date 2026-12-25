import 'package:flutter/foundation.dart';

import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

/// The cards of Home that load, fail and retry on their own.
enum HomePart {
  briefing,
  calendar,
  finance,
  routines;

  List<_Source> get _sources => switch (this) {
    briefing => const [_Source.briefing],
    calendar => const [_Source.calendar],
    finance => const [_Source.financeSummary, _Source.financeCategories],
    routines => const [_Source.routines, _Source.presets],
  };
}

/// One request whose answer is applied on its own.
enum _Source {
  summary,
  pendingActions,
  executedActions,
  smartSlot,
  briefing,
  calendar,
  financeSummary,
  financeCategories,
  routines,
  presets,
}

class HomeController extends ChangeNotifier {
  HomeController({
    required JarvisApiClient apiClient,
    VoidCallback? onWorkspaceMutated,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _onWorkspaceMutated = onWorkspaceMutated,
       _clock = clock ?? DateTime.now;

  final JarvisApiClient _apiClient;
  final VoidCallback? _onWorkspaceMutated;
  final DateTime Function() _clock;

  // Requests and local changes are numbered in the order they happen. An answer
  // older than the newest answer or change of its source is dropped.
  int _sequence = 0;
  final Map<_Source, int> _settled = <_Source, int>{};
  final Map<_Source, String> _failures = <_Source, String>{};
  final Set<HomePart> _retryingParts = <HomePart>{};
  int _latestLoad = 0;
  // The local days on which the shown briefing and calendar were asked for.
  DateTime? _briefingDay;
  DateTime? _calendarDay;
  bool _hasRoutines = false;

  DashboardSummary? _summary;
  DailyBriefingItem? _briefing;
  CalendarEventsSnapshot? _calendarEvents;
  FinanceSummaryItem? _financeSummary;
  List<FinanceCategoryItem> _financeCategories = const <FinanceCategoryItem>[];
  List<RoutineItem> _routines = const <RoutineItem>[];
  List<RoutinePresetItem> _routinePresets = const <RoutinePresetItem>[];
  RoutineRunItem? _lastRoutineRun;
  bool _isRefreshingBriefing = false;
  bool _isSubmittingRoutine = false;
  bool? _smartSlotConfigured;
  List<ActionProposalItem> _pendingProposals = const <ActionProposalItem>[];
  List<ActionProposalItem> _recentExecuted = const <ActionProposalItem>[];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _actionError;
  final Set<String> _busyProposalIds = <String>{};
  final Set<String> _busyTaskIds = <String>{};
  final Set<String> _busyRoutineIds = <String>{};
  bool _disposed = false;

  DashboardSummary? get summary => _summary;
  DailyBriefingItem? get briefing => _briefing;
  CalendarEventsSnapshot? get calendarEvents => _calendarEvents;

  /// The events of the calendar card: those on the day they were asked for,
  /// all-day events first.
  List<CalendarEventItem> get todayEvents {
    final day = _calendarDay ?? _today();
    final events = (_calendarEvents?.items ?? const <CalendarEventItem>[])
        .where((event) => event.isOn(day));
    return [
      ...events.where((event) => event.allDay),
      ...events.where((event) => !event.allDay),
    ];
  }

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
      List<ActionProposalItem>.unmodifiable(_recentExecuted);

  /// Shows the title the created task or reminder was saved with.
  void renameCreatedItem(String proposalId, String title) {
    if (!_recentExecuted.any((item) => item.id == proposalId)) {
      return;
    }
    _recentExecuted = _recentExecuted
        .map(
          (item) => item.id == proposalId
              ? item.copyWith(
                  result: CreatedItem.renameResult(
                    item.actionType,
                    item.result,
                    title,
                  ),
                )
              : item,
        )
        .toList();
    _markChanged(_Source.executedActions);
    _safeNotify();
  }

  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;

  /// A failed action, summary or action list; a failed part has its own
  /// [failureOf].
  String? get errorMessage =>
      _actionError ??
      _failures[_Source.summary] ??
      _failures[_Source.pendingActions] ??
      _failures[_Source.executedActions];

  /// Why the last request for [part] failed, or null when it did not.
  String? failureOf(HomePart part) =>
      part._sources.map((source) => _failures[source]).nonNulls.firstOrNull;

  /// Whether [part] still shows an earlier answer.
  bool hasData(HomePart part) => switch (part) {
    HomePart.briefing => _briefing != null,
    HomePart.calendar => _calendarEvents?.connected ?? false,
    HomePart.finance => _financeSummary != null,
    HomePart.routines => _hasRoutines,
  };

  bool isRetrying(HomePart part) => _retryingParts.contains(part);

  /// False until the server sent the routines once.
  bool get hasRoutines => _hasRoutines;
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

  bool _accept(_Source source, int ticket) {
    if (ticket <= (_settled[source] ?? 0)) {
      return false;
    }
    _settled[source] = ticket;
    return true;
  }

  /// Keeps answers that were asked for before a local change from undoing it.
  void _markChanged(_Source source) {
    _settled[source] = ++_sequence;
  }

  /// Forgets a failed action. A failed request stays until it is answered.
  void _clearError() {
    _actionError = null;
  }

  /// Applies what [request] returns, or keeps its failure, unless a newer
  /// answer or a local change came first.
  Future<void> _receive<T>(
    _Source source,
    Future<T> Function() request,
    void Function(T value) apply, {
    VoidCallback? onFailure,
  }) async {
    final ticket = ++_sequence;
    try {
      final value = await request();
      if (!_accept(source, ticket)) {
        return;
      }
      apply(value);
      _failures.remove(source);
    } catch (e) {
      debugPrint('Home could not load ${source.name}: $e');
      if (!_accept(source, ticket)) {
        return;
      }
      _failures[source] = e is ApiException ? e.message : e.toString();
      onFailure?.call();
    }
    _safeNotify();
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

  Future<List<ActionProposalItem>> _fetchProposals(
    String status,
    String limit,
  ) async {
    final decoded = await _apiClient.getJson(
      '/api/v1/actions',
      queryParameters: <String, String>{'status': status, 'limit': limit},
    );
    return _parseProposalList(decoded);
  }

  Future<bool?> _fetchSmartSlotConfigured() async {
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
  }

  Future<DailyBriefingItem?> _fetchTodayBriefing() async {
    final decoded = await _apiClient.getJson('/api/v1/briefings/today');
    if (decoded is Map<String, dynamic> &&
        decoded['summary_text'] is String &&
        (decoded['summary_text'] as String).trim().isNotEmpty) {
      return DailyBriefingItem.fromJson(decoded);
    }
    return null;
  }

  Future<CalendarEventsSnapshot?> _fetchCalendarEvents(DateTime today) async {
    final startOfTodayUtc = today.toUtc();
    final endOfTodayUtc = DateTime(
      today.year,
      today.month,
      today.day,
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
  }

  Future<FinanceSummaryItem?> _fetchFinanceSummary() async {
    final decoded = await _apiClient.getJson('/api/v1/finance/summary');
    if (decoded is Map<String, dynamic> &&
        decoded.containsKey('total_expense')) {
      return FinanceSummaryItem.fromJson(decoded);
    }
    return null;
  }

  Future<List<FinanceCategoryItem>> _fetchFinanceCategories() async {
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

  Future<void> _refreshRoutines() => _receive<List<RoutineItem>>(
    _Source.routines,
    _requestRoutines,
    _applyRoutines,
  );

  void _applyRoutines(List<RoutineItem> routines) {
    _routines = routines;
    _hasRoutines = true;
  }

  Future<List<RoutinePresetItem>> _fetchRoutinePresets() async {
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
  }

  DateTime _today() {
    final now = _clock().toLocal();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _request(_Source source) {
    final today = _today();
    return switch (source) {
      _Source.summary => _receive<DashboardSummary?>(
        source,
        () async {
          final decoded = await _apiClient.getJson('/api/v1/dashboard/summary');
          return decoded is Map<String, dynamic>
              ? DashboardSummary.fromJson(decoded)
              : null;
        },
        (summary) => _summary = summary ?? _summary,
      ),
      _Source.pendingActions => _receive<List<ActionProposalItem>>(
        source,
        () => _fetchProposals('pending', '20'),
        (items) => _pendingProposals = items,
      ),
      _Source.executedActions => _receive<List<ActionProposalItem>>(
        source,
        () => _fetchProposals('executed', '5'),
        (items) => _recentExecuted = items,
      ),
      _Source.smartSlot => _receive<bool?>(
        source,
        _fetchSmartSlotConfigured,
        (configured) => _smartSlotConfigured = configured,
        onFailure: () => _smartSlotConfigured = null,
      ),
      _Source.briefing => _receive<DailyBriefingItem?>(
        source,
        _fetchTodayBriefing,
        (briefing) {
          _briefing = briefing;
          _briefingDay = today;
        },
        onFailure: () {
          // An earlier day's briefing would be shown as today's.
          if (_briefingDay != _today()) {
            _briefing = null;
          }
        },
      ),
      _Source.calendar => _receive<CalendarEventsSnapshot?>(
        source,
        () => _fetchCalendarEvents(today),
        (events) {
          _calendarEvents = events;
          _calendarDay = today;
        },
        onFailure: () {
          if (_calendarDay != _today()) {
            _calendarEvents = null;
          }
        },
      ),
      _Source.financeSummary => _receive<FinanceSummaryItem?>(
        source,
        _fetchFinanceSummary,
        (summary) => _financeSummary = summary,
      ),
      _Source.financeCategories => _receive<List<FinanceCategoryItem>>(
        source,
        _fetchFinanceCategories,
        (categories) => _financeCategories = categories,
      ),
      _Source.routines => _refreshRoutines(),
      _Source.presets => _receive<List<RoutinePresetItem>>(
        source,
        _fetchRoutinePresets,
        (presets) => _routinePresets = presets,
      ),
    };
  }

  /// Asks for everything on Home. Each answer is shown as it arrives; this
  /// completes when all of them did.
  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    _isLoading = true;
    // The banner already tells these; without this, their cards would show up
    // as soon as the banner goes.
    final told = errorMessage;
    for (final part in HomePart.values) {
      for (final source in part._sources) {
        if (_failures[source] == told) {
          _failures.remove(source);
        }
      }
    }
    _clearError();
    _safeNotify();

    await Future.wait<void>(_Source.values.map(_request));

    if (loadNumber == _latestLoad) {
      _isLoading = false;
    }
    _hasLoaded = true;
    _safeNotify();
  }

  /// Asks again for one part; ignored while it is already being retried.
  Future<void> retry(HomePart part) async {
    if (!_retryingParts.add(part)) {
      return;
    }
    _safeNotify();
    try {
      await Future.wait<void>(part._sources.map(_request));
    } finally {
      _retryingParts.remove(part);
      _safeNotify();
    }
  }

  Future<void> refreshBriefing() async {
    if (_isRefreshingBriefing) {
      return;
    }
    _isRefreshingBriefing = true;
    _clearError();
    _safeNotify();

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/briefings/today/refresh',
      );
      if (decoded is Map<String, dynamic>) {
        _briefing = DailyBriefingItem.fromJson(decoded);
        _briefingDay = _today();
        _markChanged(_Source.briefing);
        _failures.remove(_Source.briefing);
      }
    } on ApiException catch (e) {
      _actionError = e.message;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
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
      _markChanged(_Source.pendingActions);
      _safeNotify();
      await load();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _actionError = e.message;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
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
      _markChanged(_Source.pendingActions);
      _safeNotify();
      await load();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _actionError = e.message;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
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
      _markChanged(_Source.executedActions);
      _safeNotify();
      await load();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _actionError = e.message;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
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
        _markChanged(_Source.summary);
      }
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _actionError = e.message;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
    _safeNotify();

    try {
      await _apiClient.postJson('/api/v1/routines/presets/$slug/install');
      _markChanged(_Source.routines);
      await _refreshRoutines();
      return true;
    } on ApiException catch (e) {
      _actionError = e.message;
      return false;
    } catch (e) {
      _actionError = e.toString();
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
        _markChanged(_Source.routines);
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
        _markChanged(_Source.routines);
      } else {
        await _refreshRoutines();
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        _routines = _routines.where((item) => item.id != routineId).toList();
        if (_lastRoutineRun?.routineId == routineId) {
          _lastRoutineRun = null;
        }
        _markChanged(_Source.routines);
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
    _clearError();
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
      _markChanged(_Source.routines);
      return true;
    } on ApiException catch (e) {
      _actionError = e.message;
      return false;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/routines/$routineId');
      _routines = _routines.where((item) => item.id != routineId).toList();
      _markChanged(_Source.routines);
      if (_lastRoutineRun?.routineId == routineId) {
        _lastRoutineRun = null;
      }
      return true;
    } on ApiException catch (e) {
      _actionError = e.message;
      return false;
    } catch (e) {
      _actionError = e.toString();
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
    _clearError();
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
      _actionError = e.message;
      return null;
    } catch (e) {
      _actionError = e.toString();
      return null;
    } finally {
      _busyRoutineIds.remove(routineId);
      _safeNotify();
    }
  }
}
