import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/storage/token_storage.dart';
import '../../core/voice/speech_settings.dart';
import '../../core/voice/voice_service.dart';
import '../chat/chat_controller.dart';

/// What the signed-in part of the app offers to a spoken request.
class QuickVoiceHost {
  const QuickVoiceHost({
    required this.chat,
    required this.saveTask,
    required this.openChat,
    this.showConversation,
    this.refresh,
  });

  final ChatController chat;

  /// Returns null when it is saved, or what went wrong.
  final Future<String?> Function(String text) saveTask;
  final VoidCallback openChat;

  /// Goes on with a conversation from the voice panel.
  final void Function(String id)? showConversation;

  /// Shows what the voice panel changed.
  final VoidCallback? refresh;
}

enum QuickVoicePhase {
  listening,

  /// The words are known; the app is still starting or busy with a reply.
  waiting,
  sending,
  answered,
  savedAsTask,
  failed,
}

/// What stands in the way, when the user can do something about it.
enum QuickVoiceProblem { microphone, model, signedOut }

/// One spoken request: listen, send it to the chat, show the reply. It listens
/// before the app has finished starting.
class QuickVoiceController extends ChangeNotifier {
  QuickVoiceController({
    required VoiceInteractionService voice,
    required Future<String?> Function() readLanguage,
    TokenStorage? storage,
  }) : _voice = voice,
       _readLanguage = readLanguage,
       _storage = storage;

  final TokenStorage? _storage;
  String? _appCode;
  String? _listeningCode;

  final VoiceInteractionService _voice;
  final Future<String?> Function() _readLanguage;

  QuickVoiceHost? _host;
  QuickVoicePhase _phase = QuickVoicePhase.listening;
  String _transcript = '';
  String? _error;
  QuickVoiceProblem? _problem;
  int _turn = 0;

  /// The last message before the request, which is not its reply.
  String? _lastMessageBefore;
  bool _disposed = false;

  QuickVoiceHost? get host => _host;
  QuickVoicePhase get phase => _phase;
  String get transcript => _transcript;
  String? get error => _error;
  QuickVoiceProblem? get problem => _problem;

  ChatMessageItem? get reply {
    if (_phase != QuickVoicePhase.sending &&
        _phase != QuickVoicePhase.answered) {
      return null;
    }
    final last = _host?.chat.messages.lastOrNull;
    return last?.role == 'assistant' && last?.id != _lastMessageBefore
        ? last
        : null;
  }

  /// Listens for a new request. A request that is being sent goes on.
  Future<void> listen() async {
    if (_disposed || _phase == QuickVoicePhase.sending) {
      return;
    }
    final turn = ++_turn;
    _transcript = '';
    _error = null;
    _problem = null;
    _setPhase(QuickVoicePhase.listening);

    await _host?.chat.stopVoiceInteraction();
    final available = await _voice.initializeSpeech();
    final language = available ? await _language() : '';
    final storage = _storage;
    if (available && storage != null) {
      // The panel has settings of its own, and they may have changed since.
      await loadSpeechSettings(storage);
    }
    if (_disposed || turn != _turn) {
      return;
    }
    if (!available) {
      _fail(
        tr('Voice input is not available. Allow the microphone for JARVIS in the phone settings.', 'Suara tidak tersedia. Izinkan mikrofon untuk JARVIS di setelan HP.'),
        QuickVoiceProblem.microphone,
      );
      return;
    }
    _appCode = language;
    _listeningCode = listeningLocale(language).substring(0, 2).toUpperCase();
    notifyListeners();
    await _voice.startListening(
      localeId: listeningLocale(language),
      onResult: (words, isFinal) {
        if (_disposed || turn != _turn || _phase != QuickVoicePhase.listening) {
          return;
        }
        _transcript = words.trim();
        if (isFinal) {
          _finish();
        } else {
          notifyListeners();
        }
      },
      onError: (message) {
        if (!_disposed &&
            turn == _turn &&
            _phase == QuickVoicePhase.listening) {
          _fail(
            _explain(message),
            message.contains('permission')
                ? QuickVoiceProblem.microphone
                : null,
          );
        }
      },
    );
  }

  /// `ID` or `EN`, once it is known what is listened for.
  String? get listeningCode => _listeningCode;

  /// Listens anew in the other language.
  Future<void> switchLanguage() async {
    if (_disposed || _phase != QuickVoicePhase.listening) {
      return;
    }
    // What is still heard in the old language does not count.
    _turn++;
    final settings = otherSpeechLanguage(_appCode);
    final storage = _storage;
    if (storage == null) {
      speechSettings.value = settings;
    } else {
      await useSpeechSettings(storage, settings);
    }
    await _voice.cancelListening();
    await listen();
  }

  Future<String> _language() async {
    try {
      return await _readLanguage() ?? 'id';
    } catch (_) {
      return 'id';
    }
  }

  /// Sends what was heard so far without waiting for a pause.
  Future<void> finishListening() async {
    if (_phase != QuickVoicePhase.listening) {
      return;
    }
    _finish();
    await _voice.stopListening();
  }

  void _finish() {
    if (_transcript.isEmpty) {
      _fail(tr('I did not hear anything.', 'Tidak ada suara yang terdengar.'));
      return;
    }
    _setPhase(QuickVoicePhase.waiting);
    _sendWhenReady();
  }

  /// Sets or removes the part of the app that answers.
  void setHost(QuickVoiceHost? host) {
    if (identical(host, _host)) {
      return;
    }
    _host?.chat.removeListener(_onChatChanged);
    _host = host;
    host?.chat.addListener(_onChatChanged);
    if (_disposed) {
      return;
    }
    notifyListeners();
    _sendWhenReady();
  }

  void _onChatChanged() {
    if (_disposed) {
      return;
    }
    notifyListeners();
    _sendWhenReady();
  }

  void _sendWhenReady() {
    final chat = _host?.chat;
    if (_phase == QuickVoicePhase.waiting &&
        chat != null &&
        chat.hasLoadedConversations &&
        !chat.isLoadingConversations &&
        !chat.isLoadingMessages &&
        !chat.isStreaming &&
        !chat.isAnalyzingImage) {
      unawaited(_send(chat));
    }
  }

  Future<void> _send(ChatController chat) async {
    _phase = QuickVoicePhase.sending;
    // An approval belongs to the reply that asked for it.
    _lastMessageBefore = chat.isAnswer(_transcript)
        ? null
        : chat.messages.lastOrNull?.id;
    final sent = await chat.sendMessage(_transcript, isSpoken: true);
    if (_disposed || _problem == QuickVoiceProblem.signedOut) {
      return;
    }
    if (sent) {
      _setPhase(QuickVoicePhase.answered);
    } else {
      _fail(
        chat.errorMessage ?? tr('$assistantName could not answer.', '$assistantName tidak bisa menjawab.'),
        chat.errorCode == 'LLM_NOT_CONFIGURED' ? QuickVoiceProblem.model : null,
      );
    }
  }

  /// Keeps the words when no language model can be reached.
  Future<void> saveAsTask() async {
    final host = _host;
    if (host == null || _transcript.isEmpty) {
      return;
    }
    final problem = await host.saveTask(_transcript);
    if (_disposed) {
      return;
    }
    if (problem == null) {
      _error = null;
      _setPhase(QuickVoicePhase.savedAsTask);
    } else {
      _fail(problem);
    }
  }

  /// The app could not start, so nothing can answer.
  void failToStart(String message) {
    if (_phase == QuickVoicePhase.waiting) {
      _fail(message);
    }
  }

  /// Nobody is signed in, so it does not matter what is said.
  void refuse(String message) {
    if (_disposed || _problem == QuickVoiceProblem.signedOut) {
      return;
    }
    _turn++;
    if (_phase == QuickVoicePhase.listening) {
      unawaited(_voice.cancelListening());
    }
    _fail(message, QuickVoiceProblem.signedOut);
  }

  void _fail(String message, [QuickVoiceProblem? problem]) {
    _error = message;
    _problem = problem;
    _setPhase(QuickVoicePhase.failed);
  }

  void _setPhase(QuickVoicePhase phase) {
    _phase = phase;
    if (!_disposed) {
      notifyListeners();
    }
  }

  static String _explain(String code) {
    if (code.contains('no_match') || code.contains('speech_timeout')) {
      return tr('I did not hear anything.', 'Tidak ada suara yang terdengar.');
    }
    if (code.contains('network') || code.contains('server')) {
      return tr('The speech recognition of this phone needs an internet connection.', 'Pengenal suara di HP ini butuh koneksi internet.');
    }
    if (code.contains('permission')) {
      return tr('Allow the microphone for JARVIS in the phone settings.', 'Izinkan mikrofon untuk JARVIS di setelan HP.');
    }
    if (code.contains('language')) {
      return tr('The speech recognition of this phone does not have your language.', 'Pengenal suara di HP ini tidak punya bahasa Anda.');
    }
    return tr('Voice input failed ($code).', 'Input suara gagal ($code).');
  }

  @override
  void dispose() {
    _disposed = true;
    _host?.chat.removeListener(_onChatChanged);
    if (_phase == QuickVoicePhase.listening) {
      unawaited(_voice.cancelListening());
    }
    super.dispose();
  }
}
