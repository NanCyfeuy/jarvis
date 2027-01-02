import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/assistant_name.dart';
import '../../core/background/proactive_sync_service.dart';
import '../../core/config/app_config.dart';
import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../workouts/workout_timer.dart';
import '../../core/device/device_time_zone.dart';
import '../../core/device/home_widgets.dart';
import '../../core/device/launcher_icon.dart';
import '../../core/faces.dart';
import '../../core/look.dart';
import '../../core/network/api_models.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/notification_privacy.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';
import '../../core/notifications/sound_settings.dart';
import '../../core/on_device/on_device_server.dart';
import '../../core/storage/token_storage.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../app_lock/app_lock.dart';
import '../backup/auto_backup.dart';
import '../home_widgets/home_widget_snapshot.dart';
import '../home/today_sections.dart';

enum AuthPhase { checking, unauthenticated, authenticated }

enum AuthFormMode { setup, login, register }

class AuthController extends ChangeNotifier {
  AuthController({
    required JarvisApiClient apiClient,
    required TokenStorage storage,
    ReminderNotificationScheduler? notificationScheduler,
    BackgroundSyncScheduler? backgroundSyncScheduler,
    ThemeMode initialThemeMode = ThemeMode.system,
    String defaultServerUrl = kDefaultServerUrl,
    Future<String?> Function() deviceTimeZone = readDeviceTimeZone,
    OnDeviceServer? onDeviceServer,
    AutoBackup? autoBackup,
    AppLock? appLock,
    this.isPanel = false,
    this.homeWidgets = const DeviceHomeWidgets(),
    this.launcherIcon = const DeviceLauncherIcon(),
    SoundSettings? sounds,
  }) : sounds = sounds ?? SoundSettings(storage: storage),
       autoBackup =
           autoBackup ?? AutoBackup(apiClient: apiClient, storage: storage),
       appLock = appLock ?? AppLock(storage: storage),
       _apiClient = apiClient,
       _storage = storage,
       _notificationScheduler =
           notificationScheduler ?? LocalReminderNotificationService(),
       _backgroundSyncScheduler =
           backgroundSyncScheduler ?? WorkmanagerBackgroundSyncScheduler(),
       _themeMode = initialThemeMode,
       _defaultServerUrl = defaultServerUrl.trim(),
       _deviceTimeZone = deviceTimeZone,
       _onDeviceServer = onDeviceServer ?? createOnDeviceServer(storage) {
    _look.addListener(_safeNotify);
    _look.addListener(_showIcon);
    _look.addListener(_applyMotion);
    _look.addListener(_applyTimer);
    timerSettings.addListener(_keepTimer);
  }

  /// The panel for the voice is there only for a moment. It leaves the
  /// automatic backup and the alarms of the routines to the app.
  final bool isPanel;

  /// Idle unless the data is on this phone.
  final AutoBackup autoBackup;

  /// Covers the app while the user is away. Off by default.
  final AppLock appLock;

  final JarvisApiClient _apiClient;
  final TokenStorage _storage;
  final ReminderNotificationScheduler _notificationScheduler;
  final BackgroundSyncScheduler _backgroundSyncScheduler;
  final String _defaultServerUrl;
  final Future<String?> Function() _deviceTimeZone;
  final OnDeviceServer _onDeviceServer;
  final HomeWidgets homeWidgets;
  final LauncherIcon launcherIcon;

  /// The sounds of notifications.
  final SoundSettings sounds;

  JarvisApiClient get apiClient => _apiClient;
  ReminderNotificationScheduler get notificationScheduler =>
      _notificationScheduler;
  BackgroundSyncScheduler get backgroundSyncScheduler =>
      _backgroundSyncScheduler;

  AuthPhase _phase = AuthPhase.checking;
  int _routineAlertTurn = 0;
  AuthFormMode _formMode = AuthFormMode.login;
  ThemeMode _themeMode;
  late final Look _look = Look(storage: _storage, apiClient: _apiClient);
  UserPreferences? _usedPreferences;
  String? _shownIcon;
  DisplaySize _displaySize = DisplaySize.medium;
  String? _serverUrl;
  HealthStatus? _healthStatus;
  AuthStatus? _authStatus;
  UserProfile? _currentUser;
  bool _isCheckingServer = false;
  bool _isSubmitting = false;
  bool _isSigningOut = false;
  String? _connectionError;
  String? _authError;
  String? _bootstrapError;
  String? _bootstrapErrorDetails;
  ServerMode? _serverMode;
  DateTime? _backupDue;
  bool _disposed = false;

  AuthPhase get phase => _phase;
  AuthFormMode get formMode => _formMode;
  ThemeMode get themeMode => _themeMode;
  AppAccent get accent => AppAccent.parse(_look['accent']);
  DisplaySize get displaySize => _displaySize;
  String get defaultServerUrl => _defaultServerUrl;
  bool get hasPresetServerUrl => _defaultServerUrl.isNotEmpty;
  String? get serverUrl => _serverUrl;
  HealthStatus? get healthStatus => _healthStatus;
  AuthStatus? get authStatus => _authStatus;
  UserProfile? get currentUser => _currentUser;
  bool get isCheckingServer => _isCheckingServer;
  bool get isSubmitting => _isSubmitting;

  /// True while the server is asked to end the session, which takes until the
  /// request timeout when it cannot be reached.
  bool get isSigningOut => _isSigningOut;
  String? get connectionError => _connectionError;
  String? get authError => _authError;
  String? get bootstrapError => _bootstrapError;

  /// More about [bootstrapError] for a bug report, without user data.
  String? get bootstrapErrorDetails => _bootstrapErrorDetails;

  /// Whether the data is on this phone, in the server inside the app.
  bool get isOnDevice => _serverMode == ServerMode.onDevice;

  /// When the data on this phone should be backed up again.
  DateTime? get backupDue => _backupDue;

  /// Whether to remind the user of the backup.
  bool get isBackupOverdue =>
      isOnDevice && (_backupDue?.isBefore(DateTime.now()) ?? false);

  /// Whether this phone can run the server inside the app.
  bool get canRunOnDevice => _onDeviceServer.isSupported;

  /// Whether the user still has to choose where the data is.
  bool get needsServerChoice =>
      canRunOnDevice && _serverMode == null && !hasPresetServerUrl;

  bool get canRegister =>
      _authStatus != null &&
      !_authStatus!.needsSetup &&
      _authStatus!.allowSignup;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    autoBackup.dispose();
    timerSettings.removeListener(_keepTimer);
    _look.dispose();
    super.dispose();
  }

  Future<void> bootstrap() async {
    _phase = AuthPhase.checking;
    _bootstrapError = null;
    _authError = null;
    _safeNotify();

    final storedTheme = await _storage.readThemeMode();
    if (storedTheme == 'dark') {
      _themeMode = ThemeMode.dark;
    } else if (storedTheme == 'light') {
      _themeMode = ThemeMode.light;
    } else if (storedTheme == 'system') {
      _themeMode = ThemeMode.system;
    }
    await _look.load();
    _showIcon();
    _applyMotion();
    _applyTimer();
    _displaySize =
        DisplaySize.values.asNameMap()[await _storage.readDisplaySize()] ??
        _displaySize;
    amountsHidden.value = await _storage.readHideAmounts();

    _serverMode = await _storage.readServerMode();
    if (isOnDevice && canRunOnDevice) {
      await _openOnDevice();
      return;
    }

    final storedUrl = await _storage.readServerUrl();
    if (_serverMode == null && (storedUrl ?? '').trim().isNotEmpty) {
      // From a version that only knew remote servers.
      _serverMode = ServerMode.remote;
    }
    final accessToken = await _storage.readAccessToken();
    final refreshToken = await _storage.readRefreshToken();
    final hasUrl = storedUrl != null && storedUrl.trim().isNotEmpty;
    _serverUrl = hasUrl
        ? storedUrl
        : (hasPresetServerUrl ? _defaultServerUrl : storedUrl);
    final hasSessionToken =
        (accessToken != null && accessToken.isNotEmpty) ||
        (refreshToken != null && refreshToken.isNotEmpty);

    if (!hasUrl || !hasSessionToken) {
      _currentUser = null;
      _bootstrapError = null;
      _phase = AuthPhase.unauthenticated;
      _safeNotify();
      return;
    }

    try {
      final profile = await _apiClient.getMe();
      _currentUser = profile;
      _bootstrapError = null;
      _phase = AuthPhase.authenticated;
      unawaited(
        _backgroundSyncScheduler.schedulePeriodicSync().catchError((_) {}),
      );
    } catch (e) {
      final isAuthRejection =
          e is ApiException &&
          (e.statusCode == 401 ||
              e.statusCode == 403 ||
              e.code == 'SESSION_EXPIRED' ||
              e.code == 'UNAUTHORIZED');
      _currentUser = null;
      if (isAuthRejection) {
        _bootstrapError = null;
        _phase = AuthPhase.unauthenticated;
      } else {
        _phase = AuthPhase.checking;
        _bootstrapError = e is ApiException ? e.message : e.toString();
      }
    }
    _safeNotify();
  }

  /// Keeps the data on this phone from now on.
  Future<void> useOnDevice({String? username, String? assistantName}) async {
    _serverMode = ServerMode.onDevice;
    _phase = AuthPhase.checking;
    _authError = null;
    _bootstrapError = null;
    _safeNotify();
    await _openOnDevice(username: username, assistantName: assistantName);
  }

  /// Shows the sign-in for a server elsewhere. The data on this phone stays and
  /// is back after [useOnDevice].
  Future<void> useRemoteServer() async {
    if (isOnDevice) {
      autoBackup.close();
      await _endTrainingTimer();
      await _notificationScheduler.cancelAllReminders();
      await _backgroundSyncScheduler.cancelAll();
      await _storage.clearTokens();
      await _storage.writeServerUrl('');
      _serverUrl = '';
      _healthStatus = null;
      _authStatus = null;
    }
    _apiClient.appKey = null;
    _serverMode = ServerMode.remote;
    await _storage.writeServerMode(ServerMode.remote);
    await _forgetChoices();
    _currentUser = null;
    _bootstrapError = null;
    _phase = AuthPhase.unauthenticated;
    await _clearHomeWidgets();
    _safeNotify();
  }

  /// Nothing of the user stays on the home screen.
  Future<void> _clearHomeWidgets() =>
      homeWidgets.reset(emptyHomeWidgetSnapshot());

  /// Shows the choice between this phone and a server again.
  void chooseServerAgain() {
    _serverMode = null;
    _safeNotify();
  }

  Future<void> restartApp() => _onDeviceServer.restartApp();

  static const Duration _backupInterval = Duration(days: 30);

  /// Called after a backup left the app, or with [after] to be asked later.
  Future<void> planNextBackup({Duration after = _backupInterval}) async {
    final due = DateTime.now().add(after);
    _backupDue = due;
    _safeNotify();
    await _storage.writeBackupDue(due);
  }

  /// Remembers that a backup with the data of [of] was handed to another app.
  Future<void> noteCopySent({required DateTime of}) async {
    await autoBackup.noteCopySent(of: of);
    final after = of.add(_backupInterval).difference(DateTime.now());
    if (!after.isNegative) {
      await planNextBackup(after: after);
    }
  }

  /// Replaces the data on this phone with a backup and starts the app again.
  /// Throws [ApiException] or [OnDeviceStartException]; nothing changed then.
  Future<void> restoreBackup(Uint8List backup, String password) async {
    final address = await _onDeviceServer.start();
    _apiClient.appKey = address.appKey;
    await _apiClient.restoreBackup(
      serverUrl: address.url,
      backup: backup,
      password: password,
    );
    autoBackup.close();
    // The backup waits for the next start now, so a failure from here on must
    // not look like a backup that was refused.
    try {
      await _storage.writeServerMode(ServerMode.onDevice);
      await _storage.writeNextWakeUp(null);
      await planNextBackup();
      // They belong to the data that goes away.
      await _endTrainingTimer();
      await _notificationScheduler.cancelAllReminders();
      await _clearHomeWidgets();
      await _look.startOver();
    } catch (_) {}
    await restartApp();
  }

  /// Leaves the phone ready for the time without the app.
  Future<void> prepareForBackground() async {
    // Taken before any wait: the user can be back before this ends.
    final turn = ++_routineAlertTurn;
    await forgetNextWakeUp();
    await _setRoutineAlerts(turn);
  }

  /// Android may freeze a closed app before its server runs, but alarms always
  /// ring. An alarm at the time of a routine leads the user back to the app,
  /// which then runs it.
  Future<void> _setRoutineAlerts(int turn) async {
    if (!isOnDevice || _phase != AuthPhase.authenticated) {
      return;
    }
    try {
      final routines = await _apiClient.getJson('/api/v1/routines');
      final preferences = await _apiClient.getJson('/api/v1/preferences');
      await _notificationScheduler.initialize();
      final alerts = planRoutineAlerts(
        [
          for (final item in (routines as Map)['items'] as List)
            RoutineItem.fromJson((item as Map).cast<String, dynamic>()),
        ],
        UserPreferences.fromJson((preferences as Map).cast<String, dynamic>()),
        DateTime.now(),
      );
      if (turn == _routineAlertTurn) {
        await _notificationScheduler.setRoutineAlerts(alerts);
      }
    } catch (_) {
      // The alarms set earlier stay.
    }
  }

  /// The open app runs routines on its own.
  Future<void> clearRoutineAlerts() async {
    _routineAlertTurn++;
    if (isOnDevice) {
      await _notificationScheduler.setRoutineAlerts(const []);
    }
  }

  /// The user may have changed a routine, so the background job has to ask the
  /// server again when it has something to do.
  Future<void> forgetNextWakeUp() async {
    if (isOnDevice) {
      await _storage.writeNextWakeUp(null).catchError((_) {});
    }
  }

  Future<void> _openOnDevice({String? username, String? assistantName}) async {
    _bootstrapErrorDetails = null;
    await forgetNextWakeUp();
    if (!isPanel) {
      unawaited(clearRoutineAlerts());
    }
    try {
      final address = await _onDeviceServer.start();
      _apiClient.appKey = address.appKey;
      final status = await _apiClient.getAuthStatus(address.url);
      final pair = await _apiClient.signInOnDevice(
        serverUrl: address.url,
        username: username,
      );
      _serverUrl = address.url;
      _currentUser = pair.user ?? await _apiClient.getMe();
      if (status.needsSetup) {
        await _useDeviceTimeZone();
      }
      if (assistantName != null) {
        await _sendAssistantName(assistantName);
      }
      await _storage.writeServerMode(ServerMode.onDevice);
      _backupDue = await _storage.readBackupDue();
      if (_backupDue == null) {
        await planNextBackup();
      }
      _bootstrapError = null;
      _phase = AuthPhase.authenticated;
      if (!isPanel) {
        unawaited(autoBackup.open());
      }
      unawaited(
        _backgroundSyncScheduler
            .schedulePeriodicSync(onDevice: true)
            .catchError((_) {}),
      );
    } on OnDeviceStartException catch (e) {
      _bootstrapError = e.message;
      _bootstrapErrorDetails = e.details;
    } on ApiException catch (e) {
      _bootstrapError = e.message;
      _bootstrapErrorDetails = '${e.statusCode} ${e.code}';
    } catch (e) {
      _bootstrapError = tr('JARVIS could not start on this phone.', 'JARVIS tidak bisa dijalankan di HP ini.');
      _bootstrapErrorDetails = '${e.runtimeType}';
    }
    _safeNotify();
  }

  /// The app can be used without this. Settings can change the name later.
  Future<void> _sendAssistantName(String name) async {
    try {
      await _apiClient.patchJson(
        '/api/v1/preferences',
        body: <String, dynamic>{'assistant_name': name},
      );
      await useAssistantName(_storage, name);
    } catch (_) {}
  }

  /// Throws [ApiException] on failure; the form that calls this shows it.
  Future<void> renameOwner(String username) async {
    final pair = await _apiClient.signInOnDevice(
      serverUrl: _serverUrl!,
      username: username,
    );
    _currentUser = pair.user ?? _currentUser;
    _safeNotify();
  }

  Future<bool> checkServer(String rawUrl) async {
    _isCheckingServer = true;
    _connectionError = null;
    _authError = null;
    _safeNotify();

    try {
      final normalized = normalizeServerUrl(rawUrl);
      final health = await _apiClient.checkHealth(normalized);
      if (!health.isOk) {
        throw ApiException(
          statusCode: 503,
          code: 'SERVER_UNHEALTHY',
          message: tr('Server health check returned status "${health.status}".', 'Server menjawab dengan status "${health.status}".'),
        );
      }
      final status = await _apiClient.getAuthStatus(normalized);
      await _storage.writeServerUrl(normalized);
      await _storage.writeServerMode(ServerMode.remote);

      _serverMode = ServerMode.remote;
      _serverUrl = normalized;
      _healthStatus = health;
      _authStatus = status;
      _formMode = status.needsSetup ? AuthFormMode.setup : AuthFormMode.login;
      _connectionError = null;
      return true;
    } on ApiException catch (e) {
      _healthStatus = null;
      _authStatus = null;
      _connectionError = e.message;
      return false;
    } catch (e) {
      _healthStatus = null;
      _authStatus = null;
      _connectionError = e.toString();
      return false;
    } finally {
      _isCheckingServer = false;
      _safeNotify();
    }
  }

  void invalidateServerCheck({String? draftUrl}) {
    if (_healthStatus == null &&
        _authStatus == null &&
        _connectionError == null &&
        _authError == null) {
      return;
    }
    if (draftUrl != null && _serverUrl != null) {
      try {
        if (normalizeServerUrl(draftUrl) == _serverUrl) {
          return;
        }
      } catch (_) {
        // Malformed URL draft invalidates the previous server check.
      }
    }
    _healthStatus = null;
    _authStatus = null;
    _connectionError = null;
    _authError = null;
    _safeNotify();
  }

  void setFormMode(AuthFormMode mode) {
    if (mode == AuthFormMode.register && !canRegister) {
      return;
    }
    if (mode == AuthFormMode.setup && (_authStatus?.needsSetup != true)) {
      return;
    }
    if (_formMode == mode && _authError == null) {
      return;
    }
    _formMode = mode;
    _authError = null;
    _safeNotify();
  }

  void setThemeMode(ThemeMode mode) {
    unawaited(_storage.writeThemeMode(mode.name).catchError((_) {}));
    if (_themeMode == mode) {
      return;
    }
    _themeMode = mode;
    _safeNotify();
  }

  /// The sign on the first screens.
  JarvisFace get face =>
      JarvisFace.values.asNameMap()[_look['face']] ?? JarvisFace.wink;

  void setFace(JarvisFace face) => _look.choose('face', face.name);

  void setAccent(AppAccent accent) => _look.choose('accent', accent.stored);

  /// The face on the home screen of the phone.
  JarvisFace get icon =>
      JarvisFace.values.asNameMap()[_look['launcher_icon']] ?? JarvisFace.wink;

  void setIcon(JarvisFace icon) => _look.choose('launcher_icon', icon.name);

  /// Also after a backup or another phone brought the choice.
  void _showIcon() {
    final name = _look['launcher_icon'];
    if (name != null && name != _shownIcon) {
      _shownIcon = name;
      unawaited(launcherIcon.choose(name));
    }
  }

  /// Takes over what the server knows about the name of the assistant and the
  /// look, also on a phone that is new.
  void usePreferences(UserPreferences preferences) {
    if (identical(preferences, _usedPreferences)) {
      return;
    }
    _usedPreferences = preferences;
    _look.use(preferences);
    unawaited(
      useAssistantName(
        _storage,
        preferences.assistantName,
      ).catchError((_) {}),
    );
  }

  static const String _hiddenFeatures = 'hidden_features';

  /// What the page with all features leaves out.
  Set<String> get hiddenFeatures => {
    for (final id in (_look[_hiddenFeatures] ?? '').split(','))
      if (id.isNotEmpty) id,
  };

  /// Also keeps the ids that only another version of the app knows.
  void setFeatureHidden(String id, {required bool isHidden}) {
    final hidden = hiddenFeatures;
    isHidden ? hidden.add(id) : hidden.remove(id);
    _look.choose(_hiddenFeatures, hidden.join(','));
  }

  static const String _todayOrder = 'today_order';
  static const String _todayHidden = 'today_hidden';
  static const String _todayLayout = 'today_layout';
  static const String _motion = 'motion';

  /// The sections of the start page.
  TodayArrangement get todayArrangement => TodayArrangement.read(
    _look[_todayOrder],
    _look[_todayHidden],
    _look[_todayLayout],
  );

  void setTodayLayout(TodayLayout layout) =>
      _look.choose(_todayLayout, layout.name);

  void setTodayOrder(List<TodaySection> order) =>
      _look.choose(_todayOrder, order.map((item) => item.name).join(','));

  /// Also keeps the names that only another version of the app knows.
  void setTodaySectionHidden(TodaySection section, bool isHidden) {
    final hidden = {
      for (final name in (_look[_todayHidden] ?? '').split(','))
        if (name.isNotEmpty) name,
    };
    isHidden ? hidden.add(section.name) : hidden.remove(section.name);
    _look.choose(_todayHidden, hidden.join(','));
  }

  MotionLevel get motion =>
      MotionLevel.values.asNameMap()[_look[_motion]] ?? MotionLevel.full;

  void setMotion(MotionLevel level) => _look.choose(_motion, level.name);

  void _applyMotion() => appMotion.value = motion;

  static const String _trainingTimer = 'training_timer';

  void _applyTimer() =>
      timerSettings.value = TimerSettings.read(_look[_trainingTimer]);

  /// What the user changes on the page of a training is a choice of this phone.
  void _keepTimer() {
    final chosen = timerSettings.value;
    if (chosen != TimerSettings.read(_look[_trainingTimer])) {
      _look.choose(_trainingTimer, chosen.encode());
    }
  }

  void resetTodayPage() {
    _look.choose(_todayOrder, '');
    _look.choose(_todayHidden, '');
    _look.choose(_todayLayout, '');
    setMotion(MotionLevel.full);
  }

  /// The next account, or the data on this phone, has choices of its own.
  Future<void> _forgetChoices() async {
    await _look.startOver(private: _hiddenFeatures);
    await useAssistantName(_storage, null).catchError((_) {});
  }

  void setDisplaySize(DisplaySize size) {
    unawaited(_storage.writeDisplaySize(size.name).catchError((_) {}));
    if (_displaySize == size) {
      return;
    }
    _displaySize = size;
    _safeNotify();
  }

  void setHideAmounts(bool hide) {
    unawaited(_storage.writeHideAmounts(hide).catchError((_) {}));
    amountsHidden.value = hide;
  }

  void setHideNotificationContents(bool hide) {
    unawaited(_storage.writeHideNotifications(hide).catchError((_) {}));
    hidesNotificationContents.value = hide;
  }

  void setAppLanguage(AppLanguage language) {
    unawaited(_storage.writeAppLanguage(language.name).catchError((_) {}));
    appLanguage.value = language;
  }

  void toggleThemeMode(Brightness currentBrightness) {
    if (currentBrightness == Brightness.dark) {
      setThemeMode(ThemeMode.light);
    } else {
      setThemeMode(ThemeMode.dark);
    }
  }

  void handleSessionExpired() {
    if (isOnDevice) {
      // There is no password to ask for: sign in again.
      _currentUser = null;
      _phase = AuthPhase.checking;
      _bootstrapError = null;
      _safeNotify();
      unawaited(_openOnDevice());
      return;
    }
    unawaited(_backgroundSyncScheduler.cancelAll().catchError((_) {}));
    _currentUser = null;
    _bootstrapError = null;
    _phase = AuthPhase.unauthenticated;
    _authError = tr('Session expired. Please sign in again.', 'Sesi berakhir. Silakan masuk lagi.');
    _safeNotify();
  }

  Future<bool> submitSetup({
    required String username,
    required String email,
    required String password,
  }) async {
    final trimmedUsername = username.trim();
    final trimmedEmail = email.trim();
    final activeServerUrl = _serverUrl;

    if (activeServerUrl == null || activeServerUrl.isEmpty) {
      _authError = tr('Check your server URL first.', 'Periksa dulu alamat server.');
      _safeNotify();
      return false;
    }
    if (trimmedUsername.isEmpty || trimmedEmail.isEmpty) {
      _authError = tr('Username and email are required.', 'Nama pengguna dan email wajib diisi.');
      _safeNotify();
      return false;
    }
    if (password.length < 8) {
      _authError = tr('Password must be at least 8 characters.', 'Kata sandi minimal 8 karakter.');
      _safeNotify();
      return false;
    }

    _isSubmitting = true;
    _authError = null;
    _safeNotify();

    try {
      final pair = await _apiClient.setupOwner(
        serverUrl: activeServerUrl,
        username: trimmedUsername,
        email: trimmedEmail,
        password: password,
      );
      _currentUser = pair.user ?? await _apiClient.getMe();
      await _useDeviceTimeZone();
      _phase = AuthPhase.authenticated;
      _authError = null;
      unawaited(
        _backgroundSyncScheduler.schedulePeriodicSync().catchError((_) {}),
      );
      return true;
    } on ApiException catch (e) {
      _authError = e.message;
      return false;
    } catch (e) {
      _authError = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<bool> submitLogin({
    required String identifier,
    required String password,
  }) async {
    final trimmedIdentifier = identifier.trim();
    final activeServerUrl = _serverUrl;

    if (activeServerUrl == null || activeServerUrl.isEmpty) {
      _authError = tr('Check your server URL first.', 'Periksa dulu alamat server.');
      _safeNotify();
      return false;
    }
    if (trimmedIdentifier.isEmpty || password.isEmpty) {
      _authError = tr('Enter both your email/username and password.', 'Isi email atau nama pengguna, dan kata sandi.');
      _safeNotify();
      return false;
    }

    _isSubmitting = true;
    _authError = null;
    _safeNotify();

    try {
      final pair = await _apiClient.login(
        serverUrl: activeServerUrl,
        identifier: trimmedIdentifier,
        password: password,
      );
      _currentUser = pair.user ?? await _apiClient.getMe();
      // The password shows more than the lock of the app asks for.
      appLock.open();
      _phase = AuthPhase.authenticated;
      _authError = null;
      unawaited(
        _backgroundSyncScheduler.schedulePeriodicSync().catchError((_) {}),
      );
      return true;
    } on ApiException catch (e) {
      _authError = e.message;
      return false;
    } catch (e) {
      _authError = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<bool> submitRegister({
    required String username,
    required String email,
    required String password,
  }) async {
    final trimmedUsername = username.trim();
    final trimmedEmail = email.trim();
    final activeServerUrl = _serverUrl;

    if (activeServerUrl == null || activeServerUrl.isEmpty) {
      _authError = tr('Check your server URL first.', 'Periksa dulu alamat server.');
      _safeNotify();
      return false;
    }
    if (trimmedUsername.isEmpty || trimmedEmail.isEmpty) {
      _authError = tr('Username and email are required.', 'Nama pengguna dan email wajib diisi.');
      _safeNotify();
      return false;
    }
    if (password.length < 8) {
      _authError = tr('Password must be at least 8 characters.', 'Kata sandi minimal 8 karakter.');
      _safeNotify();
      return false;
    }

    _isSubmitting = true;
    _authError = null;
    _safeNotify();

    try {
      final pair = await _apiClient.register(
        serverUrl: activeServerUrl,
        username: trimmedUsername,
        email: trimmedEmail,
        password: password,
      );
      _currentUser = pair.user ?? await _apiClient.getMe();
      await _useDeviceTimeZone();
      _phase = AuthPhase.authenticated;
      _authError = null;
      unawaited(
        _backgroundSyncScheduler.schedulePeriodicSync().catchError((_) {}),
      );
      return true;
    } on ApiException catch (e) {
      _authError = e.message;
      return false;
    } catch (e) {
      _authError = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  /// A new account starts in UTC, which moves its days, briefings and routines
  /// away from the user's clock. The account is usable without this, so a
  /// failure leaves UTC, which Profile can change.
  Future<void> _useDeviceTimeZone() async {
    Future<void> send() async {
      final name = await _deviceTimeZone();
      if (name != null) {
        await _apiClient.patchJson(
          '/api/v1/preferences',
          body: <String, dynamic>{'timezone': name},
        );
      }
    }

    try {
      await send().timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  /// Signs in again, which shows that the user knows the password. Throws
  /// [ApiException] when not, or when the server cannot be reached.
  Future<void> checkPassword(String password) async {
    final serverUrl = _serverUrl;
    final user = _currentUser;
    if (serverUrl == null || user == null) {
      throw ApiException(
        statusCode: 0,
        code: 'NOT_CONNECTED',
        message: tr(
          'The server has to be reached for this. Try again with a connection.',
          'Perlu tersambung ke server. Coba lagi saat ada koneksi.',
        ),
      );
    }
    await _apiClient.login(
      serverUrl: serverUrl,
      identifier: user.username,
      password: password,
    );
  }

  /// Throws [ApiException] on failure; the form that calls this shows it.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) {
    return _apiClient.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
  }

  /// Throws [ApiException] on failure; the form that calls this shows it.
  Future<void> updateAccount({
    required Map<String, String> changes,
    required String currentPassword,
  }) async {
    final decoded = await _apiClient.patchJson(
      '/api/v1/auth/me',
      body: <String, dynamic>{...changes, 'current_password': currentPassword},
    );
    if (decoded is! Map<String, dynamic>) {
      throw ApiException(
        statusCode: 500,
        code: 'INVALID_RESPONSE',
        message: tr('Unexpected profile response format', 'Profil tidak bisa dibaca'),
      );
    }
    final updated = UserProfile.fromJson(decoded);
    // The user may have signed out while the request was waiting.
    if (_currentUser?.id == updated.id) {
      _currentUser = updated;
      _safeNotify();
    }
  }

  Future<void> logout() async {
    if (_isSigningOut) {
      return;
    }
    _isSigningOut = true;
    _safeNotify();
    try {
      await _signOut();
    } finally {
      _isSigningOut = false;
      _safeNotify();
    }
  }

  /// The timer of a training belongs to the data of one account.
  Future<void> _endTrainingTimer() async {
    timerStops.value++;
    try {
      await _storage.writeWorkoutDrafts(
        withoutTimers(await _storage.readWorkoutDrafts()),
      );
    } catch (_) {
      // Its workout is not there afterwards, which ends it as well.
    }
  }

  Future<void> _signOut() async {
    await _endTrainingTimer();
    await _notificationScheduler.cancelAllReminders();
    await _backgroundSyncScheduler.cancelAll();
    try {
      await _apiClient.logout();
    } catch (_) {
      // Best-effort remote revoke; the local session ends either way.
    }
    // The tabs stay active while the server replies, so a sync may have run since.
    await _notificationScheduler.cancelAllReminders();
    _currentUser = null;
    _bootstrapError = null;
    _phase = AuthPhase.unauthenticated;
    _authError = null;
    await _forgetChoices();
    await _clearHomeWidgets();
  }
}
