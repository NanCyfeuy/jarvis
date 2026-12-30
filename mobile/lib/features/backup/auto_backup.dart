import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/device/backup_folders.dart';
import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/storage/token_storage.dart';

enum BackupInterval {
  daily(1),
  weekly(7),
  monthly(30);

  const BackupInterval(this.days);

  final int days;
}

/// What stopped the last automatic backup.
enum BackupFailure { folder, file, server }

/// A file that an automatic backup made.
@immutable
class StoredBackup {
  const StoredBackup({
    required this.name,
    required this.madeAt,
    required this.size,
  });

  factory StoredBackup.fromJson(Map<String, dynamic> json) => StoredBackup(
    name: json['name'] as String,
    madeAt: DateTime.parse(json['made_at'] as String),
    size: json['size'] as int,
  );

  final String name;
  final DateTime madeAt;

  /// In bytes.
  final int size;

  Map<String, dynamic> toJson() => {
    'name': name,
    'made_at': madeAt.toUtc().toIso8601String(),
    'size': size,
  };
}

/// Makes a backup in a folder of the phone when one is due and the app is
/// open. A closed app makes none: phones hold background work back for hours,
/// or freeze it before the server inside the app runs.
class AutoBackup extends ChangeNotifier {
  AutoBackup({
    required JarvisApiClient apiClient,
    required TokenStorage storage,
    BackupFolders folders = const BackupFolders(),
    DateTime Function() now = DateTime.now,
    Duration startDelay = const Duration(seconds: 5),
  }) : _apiClient = apiClient,
       _storage = storage,
       _folders = folders,
       _now = now,
       _startDelay = startDelay;

  final JarvisApiClient _apiClient;
  final TokenStorage _storage;
  final BackupFolders _folders;
  final DateTime Function() _now;

  /// Leaves the first seconds of the app to its pages.
  final Duration _startDelay;

  static const int keptFiles = 5;
  static const Duration _retryPause = Duration(hours: 1);

  bool _isRead = false;
  bool _isOpen = false;
  bool _isDisposed = false;
  Timer? _start;
  Future<void>? _run;
  DateTime? _lastTry;
  bool _isNoticeHidden = false;

  BackupInterval _interval = BackupInterval.weekly;
  BackupFolder? _folder;
  String? _password;
  DateTime? _lastAt;
  List<StoredBackup> _files = const [];
  Set<String>? _present;

  /// A file that is being written. When the app ends meanwhile, the rest of it
  /// is removed by the next backup.
  String? _unfinished;
  BackupFailure? _failure;
  String? _failureText;
  DateTime? _copyOf;

  bool get isOn => _password != null && _folder != null;
  bool get isRunning => _run != null;
  BackupInterval get interval => _interval;
  BackupFolder? get folder => _folder;
  DateTime? get lastAt => _lastAt;
  BackupFailure? get failure => isOn ? _failure : null;

  /// Whether the user still has to be told about [failure].
  bool get showsNotice => failure != null && !_isNoticeHidden;

  /// The day of the data in the newest copy that was sent out of the app.
  DateTime? get copyOf => _copyOf;

  /// The newest first, without files that are no longer in the folder.
  List<StoredBackup> get files => [
    for (final file in _files.reversed)
      if (_present?.contains(file.name) ?? true) file,
  ];

  String get failureText => switch (_failure) {
    BackupFailure.folder => tr(
      'The folder cannot be used any more. Choose it again.',
      'Foldernya tidak bisa dipakai lagi. Pilih lagi foldernya.',
    ),
    BackupFailure.file => tr(
      'The file could not be written. Check the free space of the phone.',
      'Berkasnya tidak bisa ditulis. Periksa ruang kosong di HP.',
    ),
    BackupFailure.server =>
      _failureText ?? tr('JARVIS did not answer.', 'JARVIS tidak menjawab.'),
    null => '',
  };

  bool get _isDue {
    final last = _lastAt;
    if (last == null) {
      return true;
    }
    final days = daysBetween(last.toLocal(), _now());
    // A clock that was set back must not stop the backups.
    return days >= _interval.days || days < 0;
  }

  /// Reads the settings, then makes a backup when one is due.
  Future<void> open() async {
    if (!_isRead) {
      try {
        _read(await _storage.readAutoBackup());
      } catch (_) {
        // Unreadable settings count as switched off.
      }
      _isRead = true;
    }
    if (_isDisposed) {
      return;
    }
    _isOpen = true;
    notifyListeners();
    resume();
  }

  /// The user is back in the app, which may have been open for days.
  void resume() {
    if (_isOpen && isOn && _isDue) {
      _start?.cancel();
      _start = Timer(_startDelay, runIfDue);
    }
  }

  /// The data is no longer on this phone.
  void close() {
    _isOpen = false;
    _start?.cancel();
  }

  @override
  void dispose() {
    _isDisposed = true;
    close();
    super.dispose();
  }

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  Future<void> turnOn({
    required String password,
    required BackupFolder folder,
  }) async {
    await _run;
    _password = password;
    _setFolder(folder);
    await _save();
    await _begin();
  }

  /// Forgets the password. The files stay.
  Future<void> turnOff() async {
    await _run;
    _start?.cancel();
    _password = null;
    _failure = null;
    await _save();
  }

  Future<void> setInterval(BackupInterval interval) async {
    await _run;
    _interval = interval;
    await _save();
    await runIfDue();
  }

  Future<BackupFolder?> pickFolder() => _folders.pick();

  /// Files in the folder used before stay there.
  Future<void> changeFolder(BackupFolder folder) async {
    await _run;
    _setFolder(folder);
    await _save();
    await _begin();
  }

  void _setFolder(BackupFolder folder) {
    if (folder.uri != _folder?.uri) {
      _files = const [];
      _present = null;
      _unfinished = null;
      _lastAt = null;
    }
    _folder = folder;
  }

  Future<void> runIfDue() async {
    final lastTry = _lastTry;
    final isTooSoon =
        _failure != null &&
        lastTry != null &&
        _now().difference(lastTry).abs() < _retryPause;
    if (_isOpen && isOn && _isDue && !isTooSoon) {
      await _begin();
    }
  }

  /// Makes a backup now. Never throws; see [failure].
  Future<void> retry() => _begin();

  Future<void> _begin() =>
      _run ??= Future<void>.microtask(_make).whenComplete(() {
        _run = null;
        _notify();
      });

  Future<void> _make() async {
    final folder = _folder!.uri;
    final now = _lastTry = _now();
    _isNoticeHidden = false;
    _notify();
    try {
      final backup = await _apiClient.createBackup(_password!);
      if (_unfinished case final unfinished?) {
        await _folders.delete(folder, unfinished);
      }
      final name = _unfinished = _filename(now);
      await _save();
      final written = await _folders.write(folder, name, backup.bytes);
      _unfinished = null;
      _files = [
        ..._files,
        StoredBackup(name: written, madeAt: now, size: backup.bytes.length),
      ];
      _lastAt = now;
      _failure = null;
      await _save();
      await _removeOldFiles(folder);
    } on BackupFolderGone {
      _failure = BackupFailure.folder;
    } on ApiException catch (e) {
      _failure = BackupFailure.server;
      _failureText = e.message;
    } catch (_) {
      _failure = BackupFailure.file;
    }
    await _save();
    await refreshFiles();
  }

  /// Removes only files that are in [_files], and keeps the newest ones.
  Future<void> _removeOldFiles(String folder) async {
    try {
      while (_files.length > keptFiles) {
        await _folders.delete(folder, _files.first.name);
        _files = _files.sublist(1);
      }
    } catch (_) {
      // The next backup tries again. This one is safe in the folder.
    }
  }

  static String _filename(DateTime time) {
    final parts = time.toIso8601String().substring(0, 19).split('T');
    return 'jarvis-auto-${parts[0]}-${parts[1].replaceAll(':', '')}'
        '.jarvisbackup';
  }

  /// Looks which files are still in the folder.
  Future<void> refreshFiles() async {
    final folder = _folder;
    if (folder == null || _files.isEmpty) {
      return;
    }
    try {
      _present = await _folders.list(folder.uri);
    } on BackupFolderGone {
      _failure = BackupFailure.folder;
    } catch (_) {
      // Keeps what is known.
    }
    _notify();
  }

  Future<Uint8List> read(StoredBackup file) =>
      _folders.read(_folder!.uri, file.name);

  /// A new backup with the stored password, to be sent somewhere else.
  Future<Uint8List> makeCopy() async =>
      (await _apiClient.createBackup(_password!)).bytes;

  /// Remembers that data of the day [of] was handed to another app.
  Future<void> noteCopySent({DateTime? of}) async {
    final time = of ?? _now();
    if (_copyOf?.isAfter(time) ?? false) {
      return;
    }
    _copyOf = time;
    await _save();
  }

  void hideNotice() {
    _isNoticeHidden = true;
    _notify();
  }

  Future<void> _save() async {
    _notify();
    try {
      await _storage.writeAutoBackup(
        jsonEncode({
          'interval': _interval.name,
          'folder': _folder?.uri,
          'folder_name': _folder?.name,
          'password': _password,
          'last_at': _lastAt?.toUtc().toIso8601String(),
          'files': [for (final file in _files) file.toJson()],
          'unfinished': _unfinished,
          'failure': _failure?.name,
          'failure_text': _failureText,
          'copy_of': _copyOf?.toUtc().toIso8601String(),
        }),
      );
    } catch (_) {
      // Holds until the app closes.
    }
  }

  void _read(String? stored) {
    if (stored == null) {
      return;
    }
    final json = jsonDecode(stored) as Map<String, dynamic>;
    DateTime? time(String key) => DateTime.tryParse('${json[key]}');
    final folder = json['folder'] as String?;
    _interval =
        BackupInterval.values.asNameMap()[json['interval']] ?? _interval;
    _folder = folder == null
        ? null
        : (uri: folder, name: '${json['folder_name']}');
    _password = json['password'] as String?;
    _lastAt = time('last_at');
    _files = [
      for (final file in json['files'] as List? ?? const [])
        StoredBackup.fromJson(file as Map<String, dynamic>),
    ];
    _unfinished = json['unfinished'] as String?;
    _failure = BackupFailure.values.asNameMap()[json['failure']];
    _failureText = json['failure_text'] as String?;
    _copyOf = time('copy_of');
  }
}
