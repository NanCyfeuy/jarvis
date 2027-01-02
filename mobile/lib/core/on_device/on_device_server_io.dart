import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:serious_python/serious_python.dart';

import '../../core/l10n.dart';
import '../storage/token_storage.dart';
import 'on_device_server.dart';

OnDeviceServer createOnDeviceServer(TokenStorage storage) =>
    PythonOnDeviceServer(storage: storage);

/// Tells this process from every other one. Android gives process numbers out
/// again, so the start time belongs to it.
String _readStartId() {
  // The second field is the name in brackets, which can hold spaces.
  final stat = File('/proc/self/stat').readAsStringSync();
  final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
  return '$pid-${fields[19]}';
}

class PythonOnDeviceServer implements OnDeviceServer {
  PythonOnDeviceServer({
    required TokenStorage storage,
    Future<Directory> Function()? dataDirectory,
    Future<void> Function(Map<String, String> environment)? launch,
    String Function() startId = _readStartId,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 60),
    this.silentRounds = 100,
  }) : _storage = storage,
       _dataDirectory = dataDirectory ?? _defaultDirectory,
       _launch = launch ?? _launchPython,
       _startId = startId,
       _httpClient = httpClient;

  final TokenStorage _storage;
  final Future<Directory> Function() _dataDirectory;
  final Future<void> Function(Map<String, String> environment) _launch;
  final String Function() _startId;
  final http.Client? _httpClient;
  final Duration timeout;

  /// How many rounds of 50 ms a launch may give no sign of life.
  final int silentRounds;

  static const _launched = 'launched';

  static Future<Directory> _defaultDirectory() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/jarvis');

  static Future<void> _launchPython(Map<String, String> environment) async {
    // Returns as soon as Python has its own thread; the program keeps running.
    final problem = await SeriousPython.run(
      appFileName: 'main.py',
      environmentVariables: environment,
    );
    if (problem != null) {
      throw StateError(problem);
    }
  }

  @override
  bool get isSupported =>
      Platform.isAndroid && Abi.current() == Abi.androidArm64;

  @override
  Future<OnDeviceAddress> start() async {
    var watch = Stopwatch()..start();
    final directory = await _dataDirectory();
    await directory.create(recursive: true);
    final startId = _startId();

    await _clearOldClaims(directory, startId);
    var attempt = 0;
    while (_claimFile(directory, startId, attempt + 1).existsSync()) {
      attempt++;
    }
    var claim = _claimFile(directory, startId, attempt);
    if (await _claim(directory, startId, attempt)) {
      await _launchFor(directory, startId, claim);
    }

    final client = _httpClient ?? http.Client();
    String? sign;
    var silent = 0;
    try {
      while (watch.elapsed < timeout) {
        // Android can end a caller in the background while it still unpacks
        // the server. Nobody else would launch it then. Rounds are counted
        // and not seconds, as Android also stops the whole process at times.
        final now = await _readClaim(claim);
        if (now == _launched || now != sign) {
          sign = now;
          silent = 0;
        } else if (++silent >= silentRounds) {
          claim = _claimFile(directory, startId, ++attempt);
          sign = null;
          silent = 0;
          watch = Stopwatch()..start();
          if (await _claim(directory, startId, attempt)) {
            await _launchFor(directory, startId, claim);
          }
        }
        final failure = await _readFile(directory, 'server-error', startId);
        if (failure != null) {
          throw _describe(failure);
        }
        final address = await _readFile(directory, 'server', startId);
        if (address != null) {
          final found = OnDeviceAddress(
            url: 'http://127.0.0.1:${address['port']}',
            appKey: '${address['app_key']}',
          );
          if (await _answers(client, found)) {
            return found;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
    throw OnDeviceStartException(
      tr('JARVIS took too long to start.', 'JARVIS terlalu lama untuk mulai.'),
      details: 'no answer after ${timeout.inSeconds} s',
    );
  }

  @override
  Future<void> restartApp() =>
      const MethodChannel('jarvis/device').invokeMethod<void>('restartApp');

  static File _claimFile(Directory directory, String startId, int attempt) =>
      File('${directory.path}/start-$startId-$attempt');

  /// True for one caller per process and attempt. Android can close the screen
  /// and open it again while the process and its server go on, and a second
  /// interpreter must not start then.
  Future<bool> _claim(Directory directory, String startId, int attempt) async {
    final claim = _claimFile(directory, startId, attempt);
    try {
      await claim.create(exclusive: true);
      return true;
    } on FileSystemException {
      if (claim.existsSync()) {
        return false;
      }
      rethrow;
    }
  }

  Future<void> _clearOldClaims(Directory directory, String startId) async {
    await for (final entry in directory.list()) {
      final name = entry.uri.pathSegments.last;
      if (name.startsWith('start-') && !name.startsWith('start-$startId-')) {
        await entry.delete().catchError((_) => entry);
      }
    }
  }

  Future<String?> _readClaim(File claim) async {
    try {
      return await claim.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// Launches the server, and writes into [claim] that it is still at it.
  Future<void> _launchFor(
    Directory directory,
    String startId,
    File claim,
  ) async {
    void write(String sign) {
      try {
        claim.writeAsStringSync(sign);
      } on FileSystemException {
        // The next one counts.
      }
    }

    var beats = 0;
    final pulse = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => write('${++beats}'),
    );
    try {
      final keys = await _storage.readOrCreateServerKeys(_newKey);
      await _launch(<String, String>{
        'JARVIS_DATA_DIR': directory.path,
        'JARVIS_START_ID': startId,
        'JARVIS_JWT_SECRET': keys.jwtSecret,
        'JARVIS_ENCRYPTION_KEY': keys.encryptionKey,
      });
      write(_launched);
    } catch (e) {
      throw OnDeviceStartException(
        tr('JARVIS could not start on this phone.', 'JARVIS tidak bisa dijalankan di HP ini.'),
        details: 'launch: ${e.runtimeType}',
      );
    } finally {
      pulse.cancel();
    }
  }

  Future<Map<String, dynamic>?> _readFile(
    Directory directory,
    String name,
    String startId,
  ) async {
    try {
      final text = await File('${directory.path}/$name.json').readAsString();
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> && decoded['start_id'] == startId
          ? decoded
          : null;
    } on FileSystemException {
      return null; // Not written yet.
    } on FormatException {
      return null;
    }
  }

  Future<bool> _answers(http.Client client, OnDeviceAddress address) async {
    try {
      final response = await client
          .get(Uri.parse('${address.url}/health'))
          .timeout(const Duration(seconds: 2));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  OnDeviceStartException _describe(Map<String, dynamic> failure) {
    final message = '${failure['message'] ?? ''}';
    final trace = failure['trace'];
    return OnDeviceStartException(
      message.isEmpty ? tr('JARVIS could not start on this phone.', 'JARVIS tidak bisa dijalankan di HP ini.') : message,
      details: [
        '${failure['type']}',
        if (trace is List) ...trace.map((line) => '$line'),
      ].join('\n'),
    );
  }

  static String _newKey() {
    final random = Random.secure();
    return base64UrlEncode(List.generate(32, (_) => random.nextInt(256)));
  }
}
