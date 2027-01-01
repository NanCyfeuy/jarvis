import 'package:flutter/foundation.dart';

import '../../core/models/focus_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/focus_status.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';

/// What a session is for. All parts can be left out.
typedef FocusWish = ({String? taskId, String? title, String? course});

const FocusWish noFocusWish = (taskId: null, title: null, course: null);

class FocusController extends ChangeNotifier {
  FocusController({
    required JarvisApiClient apiClient,
    required ReminderNotificationScheduler notificationScheduler,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _notificationScheduler = notificationScheduler,
       _clock = clock ?? DateTime.now;

  static const _path = '/api/v1/focus';

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final DateTime Function() _clock;

  FocusState? _state;
  FocusWish _wish = noFocusWish;

  /// How far the clock of the server is ahead of this phone.
  Duration _offset = Duration.zero;
  bool _isSaving = false;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  FocusPeriod _period = FocusPeriod.week;
  FocusStats? _stats;
  String? _statsError;
  int _latestStats = 0;

  /// Null until the server answered once.
  FocusState? get state => _state;
  FocusSession? get session => _state?.session;
  FocusLengths get lengths => _state?.lengths ?? const FocusLengths();
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;

  /// What the next session is for.
  FocusWish get wish => _wish;

  FocusPeriod get period => _period;

  /// Null while the answer for [period] is awaited.
  FocusStats? get stats => _stats;
  String? get statsError => _statsError;

  /// Whether the user can hear the end of a session.
  bool get alarmIsBlocked =>
      _notificationScheduler.permissionStatus ==
      ReminderNotificationPermissionStatus.denied;

  /// When [session] ends by the clock of this phone.
  DateTime _endOf(FocusSession session) => session.endsAt.subtract(_offset);

  /// Follows from the end of the session, so it is right after the app was
  /// closed as well.
  Duration get left {
    final session = this.session;
    if (session == null) {
      return Duration.zero;
    }
    final left = session.pausedAt == null
        ? _endOf(session).difference(_clock())
        : session.endsAt.difference(session.pausedAt!);
    return left.isNegative ? Duration.zero : left;
  }

  /// Whether a session or a break runs or is paused.
  bool get isOpen =>
      session != null && (session!.isPaused || left > Duration.zero);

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

  void setWish(FocusWish wish) {
    _wish = wish;
    _notify();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    try {
      final decoded = await _apiClient.getJson(_path);
      if (loadNumber != _latestLoad || _disposed) {
        return;
      }
      await _use(decoded);
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _keepError(error);
      }
    }
    _notify();
  }

  void _keepError(Object error) {
    _errorMessage = error is ApiException ? error.message : error.toString();
  }

  /// Shows what the server answered and sets the alarm for it.
  Future<void> _use(Object? decoded, {bool wasStopped = false}) async {
    final state = FocusState.fromJson(decoded! as Map<String, dynamic>);
    _offset = state.now.difference(_clock());
    _state = state;
    _errorMessage = null;
    final session = state.session;
    if (session != null && !session.isBreak) {
      _wish = (
        taskId: session.taskId,
        title: session.title,
        course: session.course,
      );
    }
    _notify();
    // The alarm of a session that ended by itself may be about to ring.
    if (session != null && !isOpen && !wasStopped) {
      await _notificationScheduler.setFocusStatus(null);
      return;
    }
    final epoch = _notificationScheduler.lifecycleEpoch;
    await _notificationScheduler.initialize();
    if (_disposed ||
        !identical(state, _state) ||
        _notificationScheduler.lifecycleEpoch != epoch) {
      return;
    }
    await _notificationScheduler.setFocusAlerts(
      session == null
          ? const []
          : planFocusAlert(session, state.next, _endOf(session), _clock()),
    );
    // Signed out, or a newer answer, while the alarm was set.
    if (_disposed ||
        !identical(state, _state) ||
        _notificationScheduler.lifecycleEpoch != epoch) {
      return;
    }
    await _notificationScheduler.setFocusStatus(
      session == null
          ? null
          : planFocusStatus(session, _endOf(session), left, _clock()),
    );
  }

  /// Starts to focus on [wish], which also ends a break.
  Future<bool> startFocus() => _post('start', {
    'kind': 'focus',
    'task_id': _wish.taskId,
    'course': _wish.course,
  });

  Future<bool> startBreak() => _post('start', {'kind': 'break'});
  Future<bool> pause() => _post('pause');
  Future<bool> resume() => _post('resume');
  Future<bool> stop() => _post('stop');
  Future<bool> restart() => _post('restart');

  Future<bool> _post(String action, [Map<String, dynamic>? body]) => _write(
    () => _apiClient.postJson('$_path/$action', body: body ?? const {}),
    wasStopped: true,
  );

  /// Counts from the next session on.
  Future<bool> setLengths(FocusLengths lengths) => _write(
    () => _apiClient.putJson('$_path/lengths', body: lengths.toJson()),
  );

  /// Deletes a session that is over. Its time no longer counts then.
  Future<bool> deleteSession(String id) async {
    final isDeleted = await _write(
      () => _apiClient.delete('$_path/sessions/$id'),
      wasStopped: true,
    );
    await loadStats();
    return isDeleted;
  }

  /// False with [errorMessage] when the server refused it.
  Future<bool> _write(
    Future<Object?> Function() request, {
    bool wasStopped = false,
  }) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    // An older answer would bring back what was before.
    _latestLoad++;
    _notify();
    var isStored = false;
    try {
      final decoded = await request();
      if (_disposed) {
        return true;
      }
      isStored = true;
      await _use(decoded, wasStopped: wasStopped);
    } catch (error) {
      if (!isStored) {
        // Such as a task that was deleted, or a session that just ended.
        await load();
      }
      _keepError(error);
    } finally {
      _isSaving = false;
      _notify();
    }
    return isStored;
  }

  Future<void> showPeriod(FocusPeriod period) {
    if (period != _period) {
      _stats = null;
    }
    _period = period;
    return loadStats();
  }

  Future<void> loadStats() async {
    final loadNumber = ++_latestStats;
    _statsError = null;
    _notify();
    try {
      final decoded = await _apiClient.getJson(
        '$_path/stats',
        queryParameters: {'period': _period.name},
      );
      final stats = FocusStats.fromJson(decoded as Map<String, dynamic>);
      if (loadNumber == _latestStats) {
        _stats = stats;
      }
    } catch (error) {
      if (loadNumber == _latestStats) {
        _statsError = error is ApiException ? error.message : error.toString();
      }
    }
    _notify();
  }
}
