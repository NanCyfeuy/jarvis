import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'models/domain_models.dart';
import 'network/jarvis_api_client.dart';
import 'storage/token_storage.dart';

/// How the app looks, as names and values that the user chose. The phone keeps
/// them for the first frame and for work without the app; the server keeps them
/// with the data of the user, so that they are in the backup.
class Look extends ChangeNotifier {
  Look({required TokenStorage storage, JarvisApiClient? apiClient})
    : _storage = storage,
      _apiClient = apiClient;

  final TokenStorage _storage;

  /// Null where the look is only read.
  final JarvisApiClient? _apiClient;

  Map<String, String> _values = const {};

  /// Whether the server does not have the choices of this phone yet.
  bool _isUnsent = false;
  bool _isSending = false;
  bool _isDisposed = false;

  /// When the server got the newest choice. An answer from before is stale.
  DateTime? _sentAt;

  /// Null until the user chose something for [name].
  String? operator [](String name) => _values[name];

  Future<void> load() async {
    try {
      final stored = await _storage.readLook();
      final accent = await _storage.readAccent();
      final decoded = stored == null ? const {} : jsonDecode(stored) as Map;
      _values = {
        'accent': ?accent,
        ...?(decoded['values'] as Map?)?.cast<String, String>(),
      };
      _isUnsent = decoded['is_unsent'] == true;
    } catch (_) {
      // The defaults are better than an app that does not start.
      _values = const {};
      _isUnsent = false;
    }
  }

  void choose(String name, String value) {
    if (_values[name] == value) {
      return;
    }
    _change({..._values, name: value}, isUnsent: true);
    unawaited(_send());
  }

  /// Takes over what the server has. What only this phone knows goes there.
  void use(UserPreferences preferences) {
    final onServer = preferences.look;
    if (onServer == null) {
      return;
    }
    if (_isUnsent) {
      _change({...onServer, ..._values}, isUnsent: true);
      unawaited(_send());
      return;
    }
    if (_sentAt?.isAfter(preferences.updatedAt) ?? false) {
      return;
    }
    final all = {..._values, ...onServer};
    final isNewForServer = !mapEquals(all, onServer);
    if (isNewForServer || !mapEquals(all, _values)) {
      _change(all, isUnsent: isNewForServer);
    }
    if (isNewForServer) {
      unawaited(_send());
    }
  }

  /// Lets the data that comes next decide: a backup, or another account, which
  /// does not get [private].
  Future<void> startOver({String? private}) async {
    _values = Map.unmodifiable({..._values}..remove(private));
    _isUnsent = false;
    _sentAt = null;
    await _save();
  }

  void _change(Map<String, String> values, {required bool isUnsent}) {
    _values = Map.unmodifiable(values);
    _isUnsent = isUnsent;
    unawaited(_save());
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  Future<void> _save() async {
    try {
      await _storage.writeLook(
        jsonEncode({'values': _values, 'is_unsent': _isUnsent}),
      );
    } catch (_) {
      // The choice holds until the app is closed, and the server has it.
    }
  }

  /// What fails is sent again with the next answer of the server.
  Future<void> _send() async {
    final apiClient = _apiClient;
    if (_isSending || apiClient == null) {
      return;
    }
    _isSending = true;
    try {
      while (_isUnsent && !_isDisposed) {
        final sent = _values;
        final answer = await apiClient.patchJson(
          '/api/v1/preferences',
          body: <String, dynamic>{'look': sent},
        );
        _sentAt = UserPreferences.fromJson(
          (answer as Map).cast<String, dynamic>(),
        ).updatedAt;
        if (identical(sent, _values)) {
          _isUnsent = false;
          await _save();
        }
      }
    } catch (_) {
    } finally {
      _isSending = false;
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
