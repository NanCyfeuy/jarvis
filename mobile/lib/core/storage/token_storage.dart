import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the data is: in a server inside this app, or on a server elsewhere.
enum ServerMode { onDevice, remote }

/// The secrets of the server inside the app. Losing [encryptionKey] makes the
/// stored API keys and connected accounts unreadable.
class ServerKeys {
  const ServerKeys({required this.jwtSecret, required this.encryptionKey});

  final String jwtSecret;
  final String encryptionKey;
}

abstract class TokenStorage {
  /// Null until the user chose one.
  Future<ServerMode?> readServerMode();

  Future<void> writeServerMode(ServerMode mode);

  /// Kept by [clearTokens] and [clearAll]: the data on the phone outlives a
  /// session. A key is 32 random bytes in URL-safe Base64.
  Future<ServerKeys> readOrCreateServerKeys(String Function() newKey);

  /// When the closed app has to work again, or null when that is unknown.
  Future<DateTime?> readNextWakeUp();

  Future<void> writeNextWakeUp(DateTime? time);

  /// When the data on this phone should be backed up again.
  Future<DateTime?> readBackupDue();

  Future<void> writeBackupDue(DateTime time);

  /// The settings, password and state of the automatic backups. Kept by
  /// [clearTokens] and [clearAll], like the data on this phone.
  Future<String?> readAutoBackup();

  Future<void> writeAutoBackup(String settings);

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

  /// The main colour, as versions before [readLook] stored it.
  Future<String?> readAccent();

  /// What the user chose for the look of the app, as JSON.
  Future<String?> readLook();

  Future<void> writeLook(String look);

  /// The name of the assistant, or null while it has the default one.
  Future<String?> readAssistantName();

  Future<void> writeAssistantName(String? name);

  Future<String?> readDisplaySize();

  Future<void> writeDisplaySize(String size);

  Future<bool> readHideAmounts();

  Future<void> writeHideAmounts(bool hide);

  /// Whether notes show ticked lines where they are, instead of in a group.
  Future<bool> readKeepTickedInPlace();

  Future<void> writeKeepTickedInPlace(bool keep);

  /// How replies of the assistant are read aloud. Null until that was chosen.
  Future<String?> readSpeech();

  Future<void> writeSpeech(String settings);

  /// How the app locks itself, with the hash of its PIN. Null while that is off.
  /// Kept by [clearTokens] and [clearAll], like the data on this phone.
  Future<String?> readAppLock();

  Future<void> writeAppLock(String? settings);

  /// The wrong PINs in a row. Kept like [readAppLock].
  Future<String?> readLockTries();

  Future<void> writeLockTries(String? tries);

  Future<bool> readHideNotifications();

  Future<void> writeHideNotifications(bool hide);

  /// The sounds of notifications on this phone, as JSON. Null while all of them
  /// are the default. Kept by [clearTokens] and [clearAll], like the
  /// notification channels of Android that belong to them.
  Future<String?> readNotificationSounds();

  Future<void> writeNotificationSounds(String sounds);

  /// Whether a notification tells about the summary of the week.
  Future<bool> readWeeklyNotice();

  Future<void> writeWeeklyNotice(bool isOn);

  Future<String?> readLastBriefingNotifiedDate();

  Future<void> writeLastBriefingNotifiedDate(String dateIso);

  /// Remembers that the user finished a reminder from its notification. The
  /// server may be off at that time, so it is told later.
  Future<void> addFinishedReminder(String reminderId, DateTime time);

  /// When each of them was finished, by reminder id.
  Future<Map<String, DateTime>> readFinishedReminders();

  Future<void> removeFinishedReminder(String reminderId);

  /// The language the user speaks, for when the server has not answered yet.
  Future<String?> readLanguage();

  Future<void> writeLanguage(String language);

  /// The language of the texts in the app, or null until the user chose one.
  Future<String?> readAppLanguage();

  Future<void> writeAppLanguage(String language);

  /// The filters of the task list as the user left them.
  Future<String?> readTaskFilters();

  Future<void> writeTaskFilters(String filters);

  /// Trainings that were not saved yet, or null without one.
  Future<String?> readWorkoutDrafts();

  Future<void> writeWorkoutDrafts(String? drafts);
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const String _serverModeKey = 'jarvis_server_mode';
  static const String _jwtSecretKey = 'jarvis_on_device_jwt_secret';
  static const String _encryptionKeyKey = 'jarvis_on_device_encryption_key';
  static const String _nextWakeUpKey = 'jarvis_on_device_next_wake_up';
  static const String _backupDueKey = 'jarvis_on_device_backup_due';
  static const String _autoBackupKey = 'jarvis_on_device_auto_backup';
  static const String _serverUrlKey = 'jarvis_server_url';
  static const String _accessTokenKey = 'jarvis_access_token';
  static const String _refreshTokenKey = 'jarvis_refresh_token';
  static const String _themeModeKey = 'jarvis_theme_mode';
  static const String _accentKey = 'jarvis_accent';
  static const String _lookKey = 'jarvis_look';
  static const String _assistantNameKey = 'jarvis_assistant_name';
  static const String _displaySizeKey = 'jarvis_display_size';
  static const String _hideAmountsKey = 'jarvis_hide_amounts';
  static const String _speechKey = 'jarvis_read_aloud';
  static const String _keepTickedKey = 'jarvis_notes_keep_ticked';
  static const String _appLockKey = 'jarvis_app_lock';
  static const String _lockTriesKey = 'jarvis_app_lock_tries';
  static const String _hideNotificationsKey = 'jarvis_hide_notifications';
  static const String _notificationSoundsKey = 'jarvis_notification_sounds';
  static const String _weeklyNoticeKey = 'jarvis_weekly_notice';
  static const String _lastBriefingNotifiedDateKey =
      'jarvis_last_briefing_notified_date';

  static const String _languageKey = 'jarvis_language';
  static const String _appLanguageKey = 'jarvis_app_language';
  static const String _taskFiltersKey = 'jarvis_task_filters';
  static const String _workoutDraftsKey = 'jarvis_workout_drafts';

  // One entry per reminder, because the app and a notification can write at the
  // same time.
  static const String _finishedReminderPrefix = 'jarvis_finished_reminder_';

  final FlutterSecureStorage _storage;

  @override
  Future<ServerMode?> readServerMode() async =>
      ServerMode.values.asNameMap()[await _storage.read(key: _serverModeKey)];

  @override
  Future<void> writeServerMode(ServerMode mode) =>
      _storage.write(key: _serverModeKey, value: mode.name);

  @override
  Future<ServerKeys> readOrCreateServerKeys(String Function() newKey) async {
    Future<String> readOrCreate(String name) async {
      final stored = await _storage.read(key: name);
      if (stored != null && stored.isNotEmpty) {
        return stored;
      }
      final created = newKey();
      await _storage.write(key: name, value: created);
      return created;
    }

    return ServerKeys(
      jwtSecret: await readOrCreate(_jwtSecretKey),
      encryptionKey: await readOrCreate(_encryptionKeyKey),
    );
  }

  @override
  Future<DateTime?> readNextWakeUp() async =>
      DateTime.tryParse(await _storage.read(key: _nextWakeUpKey) ?? '');

  @override
  Future<void> writeNextWakeUp(DateTime? time) => _storage.write(
    key: _nextWakeUpKey,
    value: time?.toUtc().toIso8601String(),
  );

  @override
  Future<DateTime?> readBackupDue() async =>
      DateTime.tryParse(await _storage.read(key: _backupDueKey) ?? '');

  @override
  Future<void> writeBackupDue(DateTime time) => _storage.write(
    key: _backupDueKey,
    value: time.toUtc().toIso8601String(),
  );

  @override
  Future<String?> readAutoBackup() => _storage.read(key: _autoBackupKey);

  @override
  Future<void> writeAutoBackup(String settings) =>
      _storage.write(key: _autoBackupKey, value: settings);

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
    await _storage.delete(key: _serverModeKey);
    await _storage.delete(key: _serverUrlKey);
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _themeModeKey);
    await _storage.delete(key: _accentKey);
    await _storage.delete(key: _lookKey);
    await _storage.delete(key: _assistantNameKey);
    await _storage.delete(key: _displaySizeKey);
    await _storage.delete(key: _hideAmountsKey);
    await _storage.delete(key: _speechKey);
    await _storage.delete(key: _keepTickedKey);
    await _storage.delete(key: _weeklyNoticeKey);
    await _storage.delete(key: _lastBriefingNotifiedDateKey);
    await _storage.delete(key: _workoutDraftsKey);
  }

  @override
  Future<String?> readThemeMode() => _storage.read(key: _themeModeKey);

  @override
  Future<void> writeThemeMode(String mode) =>
      _storage.write(key: _themeModeKey, value: mode);

  @override
  Future<String?> readAccent() => _storage.read(key: _accentKey);

  @override
  Future<String?> readLook() => _storage.read(key: _lookKey);

  @override
  Future<void> writeLook(String look) =>
      _storage.write(key: _lookKey, value: look);

  @override
  Future<String?> readAssistantName() => _storage.read(key: _assistantNameKey);

  @override
  Future<void> writeAssistantName(String? name) =>
      _storage.write(key: _assistantNameKey, value: name);

  @override
  Future<String?> readDisplaySize() => _storage.read(key: _displaySizeKey);

  @override
  Future<void> writeDisplaySize(String size) =>
      _storage.write(key: _displaySizeKey, value: size);

  @override
  Future<bool> readHideAmounts() async =>
      await _storage.read(key: _hideAmountsKey) == 'true';

  @override
  Future<void> writeHideAmounts(bool hide) =>
      _storage.write(key: _hideAmountsKey, value: '$hide');

  @override
  Future<bool> readKeepTickedInPlace() async =>
      await _storage.read(key: _keepTickedKey) == 'true';

  @override
  Future<void> writeKeepTickedInPlace(bool keep) =>
      _storage.write(key: _keepTickedKey, value: '$keep');

  @override
  Future<String?> readSpeech() => _storage.read(key: _speechKey);

  @override
  Future<void> writeSpeech(String settings) =>
      _storage.write(key: _speechKey, value: settings);

  @override
  Future<String?> readAppLock() => _storage.read(key: _appLockKey);

  @override
  Future<void> writeAppLock(String? settings) =>
      _storage.write(key: _appLockKey, value: settings);

  @override
  Future<String?> readLockTries() => _storage.read(key: _lockTriesKey);

  @override
  Future<void> writeLockTries(String? tries) =>
      _storage.write(key: _lockTriesKey, value: tries);

  @override
  Future<bool> readHideNotifications() async =>
      await _storage.read(key: _hideNotificationsKey) == 'true';

  @override
  Future<void> writeHideNotifications(bool hide) =>
      _storage.write(key: _hideNotificationsKey, value: '$hide');

  @override
  Future<String?> readNotificationSounds() =>
      _storage.read(key: _notificationSoundsKey);

  @override
  Future<void> writeNotificationSounds(String sounds) =>
      _storage.write(key: _notificationSoundsKey, value: sounds);

  @override
  Future<bool> readWeeklyNotice() async =>
      await _storage.read(key: _weeklyNoticeKey) == 'on';

  @override
  Future<void> writeWeeklyNotice(bool isOn) => isOn
      ? _storage.write(key: _weeklyNoticeKey, value: 'on')
      : _storage.delete(key: _weeklyNoticeKey);

  @override
  Future<String?> readLastBriefingNotifiedDate() =>
      _storage.read(key: _lastBriefingNotifiedDateKey);

  @override
  Future<void> writeLastBriefingNotifiedDate(String dateIso) =>
      _storage.write(key: _lastBriefingNotifiedDateKey, value: dateIso);

  @override
  Future<void> addFinishedReminder(String reminderId, DateTime time) =>
      _storage.write(
        key: '$_finishedReminderPrefix$reminderId',
        value: time.toUtc().toIso8601String(),
      );

  @override
  Future<Map<String, DateTime>> readFinishedReminders() async {
    final entries = await _storage.readAll();
    return <String, DateTime>{
      for (final MapEntry(:key, :value) in entries.entries)
        if (key.startsWith(_finishedReminderPrefix))
          key.substring(_finishedReminderPrefix.length): ?DateTime.tryParse(
            value,
          ),
    };
  }

  @override
  Future<void> removeFinishedReminder(String reminderId) =>
      _storage.delete(key: '$_finishedReminderPrefix$reminderId');

  @override
  Future<String?> readLanguage() => _storage.read(key: _languageKey);

  @override
  Future<void> writeLanguage(String language) =>
      _storage.write(key: _languageKey, value: language);

  @override
  Future<String?> readAppLanguage() => _storage.read(key: _appLanguageKey);

  @override
  Future<void> writeAppLanguage(String language) =>
      _storage.write(key: _appLanguageKey, value: language);

  @override
  Future<String?> readTaskFilters() => _storage.read(key: _taskFiltersKey);

  @override
  Future<void> writeTaskFilters(String filters) =>
      _storage.write(key: _taskFiltersKey, value: filters);

  @override
  Future<String?> readWorkoutDrafts() => _storage.read(key: _workoutDraftsKey);

  @override
  Future<void> writeWorkoutDrafts(String? drafts) =>
      _storage.write(key: _workoutDraftsKey, value: drafts);
}

class MemoryTokenStorage implements TokenStorage {
  MemoryTokenStorage({
    ServerMode? initialServerMode,
    String? initialServerUrl,
    String? initialAccessToken,
    String? initialRefreshToken,
    String? initialThemeMode,
    String? initialAccent,
    String? initialLastBriefingNotifiedDate,
  })  : _serverMode = initialServerMode,
        _serverUrl = initialServerUrl,
        _accessToken = initialAccessToken,
        _refreshToken = initialRefreshToken,
        _themeMode = initialThemeMode,
        _accent = initialAccent,
        _lastBriefingNotifiedDate = initialLastBriefingNotifiedDate;

  ServerMode? _serverMode;
  ServerKeys? _serverKeys;
  DateTime? _nextWakeUp;
  DateTime? _backupDue;
  String? _autoBackup;
  String? _serverUrl;
  String? _accessToken;
  String? _refreshToken;
  String? _themeMode;
  String? _accent;
  String? _look;
  String? _assistantName;
  String? _displaySize;
  bool _hideAmounts = false;
  bool _keepTicked = false;
  String? _speech;
  String? _appLock;
  String? _lockTries;
  bool _hideNotifications = false;
  String? _notificationSounds;
  bool _weeklyNotice = false;
  String? _lastBriefingNotifiedDate;

  @override
  Future<ServerMode?> readServerMode() async => _serverMode;

  @override
  Future<void> writeServerMode(ServerMode mode) async {
    _serverMode = mode;
  }

  @override
  Future<ServerKeys> readOrCreateServerKeys(String Function() newKey) async =>
      _serverKeys ??= ServerKeys(jwtSecret: newKey(), encryptionKey: newKey());

  @override
  Future<DateTime?> readNextWakeUp() async => _nextWakeUp;

  @override
  Future<void> writeNextWakeUp(DateTime? time) async {
    _nextWakeUp = time;
  }

  @override
  Future<DateTime?> readBackupDue() async => _backupDue;

  @override
  Future<void> writeBackupDue(DateTime time) async {
    _backupDue = time;
  }

  @override
  Future<String?> readAutoBackup() async => _autoBackup;

  @override
  Future<void> writeAutoBackup(String settings) async {
    _autoBackup = settings;
  }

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
    _serverMode = null;
    _serverUrl = null;
    _accessToken = null;
    _refreshToken = null;
    _themeMode = null;
    _accent = null;
    _look = null;
    _assistantName = null;
    _displaySize = null;
    _hideAmounts = false;
    _speech = null;
    _keepTicked = false;
    _weeklyNotice = false;
    _lastBriefingNotifiedDate = null;
    _workoutDrafts = null;
  }

  @override
  Future<String?> readThemeMode() async => _themeMode;

  @override
  Future<void> writeThemeMode(String mode) async {
    _themeMode = mode;
  }

  @override
  Future<String?> readAccent() async => _accent;

  @override
  Future<String?> readLook() async => _look;

  @override
  Future<void> writeLook(String look) async {
    _look = look;
  }

  @override
  Future<String?> readAssistantName() async => _assistantName;

  @override
  Future<void> writeAssistantName(String? name) async {
    _assistantName = name;
  }

  @override
  Future<String?> readDisplaySize() async => _displaySize;

  @override
  Future<void> writeDisplaySize(String size) async {
    _displaySize = size;
  }

  @override
  Future<bool> readHideAmounts() async => _hideAmounts;

  @override
  Future<void> writeHideAmounts(bool hide) async {
    _hideAmounts = hide;
  }

  @override
  Future<bool> readKeepTickedInPlace() async => _keepTicked;

  @override
  Future<void> writeKeepTickedInPlace(bool keep) async {
    _keepTicked = keep;
  }

  @override
  Future<String?> readSpeech() async => _speech;

  @override
  Future<void> writeSpeech(String settings) async => _speech = settings;

  @override
  Future<String?> readAppLock() async => _appLock;

  @override
  Future<void> writeAppLock(String? settings) async {
    _appLock = settings;
  }

  @override
  Future<String?> readLockTries() async => _lockTries;

  @override
  Future<void> writeLockTries(String? tries) async {
    _lockTries = tries;
  }

  @override
  Future<bool> readHideNotifications() async => _hideNotifications;

  @override
  Future<void> writeHideNotifications(bool hide) async {
    _hideNotifications = hide;
  }

  @override
  Future<String?> readNotificationSounds() async => _notificationSounds;

  @override
  Future<void> writeNotificationSounds(String sounds) async {
    _notificationSounds = sounds;
  }

  @override
  Future<bool> readWeeklyNotice() async => _weeklyNotice;

  @override
  Future<void> writeWeeklyNotice(bool isOn) async => _weeklyNotice = isOn;

  @override
  Future<String?> readLastBriefingNotifiedDate() async =>
      _lastBriefingNotifiedDate;

  @override
  Future<void> writeLastBriefingNotifiedDate(String dateIso) async {
    _lastBriefingNotifiedDate = dateIso;
  }

  final Map<String, DateTime> _finishedReminders = <String, DateTime>{};

  @override
  Future<void> addFinishedReminder(String reminderId, DateTime time) async {
    _finishedReminders[reminderId] = time;
  }

  @override
  Future<Map<String, DateTime>> readFinishedReminders() async =>
      Map<String, DateTime>.of(_finishedReminders);

  @override
  Future<void> removeFinishedReminder(String reminderId) async {
    _finishedReminders.remove(reminderId);
  }

  String? _language;

  @override
  Future<String?> readLanguage() async => _language;

  @override
  Future<void> writeLanguage(String language) async {
    _language = language;
  }

  String? _appLanguage;
  String? _taskFilters;
  String? _workoutDrafts;

  @override
  Future<String?> readAppLanguage() async => _appLanguage;

  @override
  Future<void> writeAppLanguage(String language) async {
    _appLanguage = language;
  }

  @override
  Future<String?> readTaskFilters() async => _taskFilters;

  @override
  Future<void> writeTaskFilters(String filters) async {
    _taskFilters = filters;
  }

  @override
  Future<String?> readWorkoutDrafts() async => _workoutDrafts;

  @override
  Future<void> writeWorkoutDrafts(String? drafts) async {
    _workoutDrafts = drafts;
  }
}
